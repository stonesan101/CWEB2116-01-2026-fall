import 'dart:convert';
import 'dart:io' show HeaderValue, HttpConnectionInfo, stderr;
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http_parser/http_parser.dart';
import 'package:mime/mime.dart';
import 'package:shelf/shelf.dart';

/// `model_versions.confidence_threshold`'s default, used when there is no
/// active model to read it from (Story #58).
const defaultConfidenceThreshold = 0.7;

/// Largest image `POST /api/identify` accepts.
const defaultMaxImageBytes = 5 * 1024 * 1024;

/// Room for multipart boundaries and part headers on top of the image itself.
const _multipartOverheadBytes = 16 * 1024;

/// What the object-recognition step decided about an image.
class Classification {
  const Classification({
    required this.label,
    required this.confidence,
    this.modelVersion,
    this.cardId,
    this.known = false,
  });

  final String label;
  final double confidence;
  final String? modelVersion;

  /// TCGdex id of the best matching card, e.g. `sv03.5-025` (Story #53).
  final String? cardId;

  /// False when the score is below the model's unknown threshold.
  final bool known;

  Map<String, dynamic> toJson() => {
        'label': label,
        'confidence': confidence,
        'modelVersion': modelVersion,
        'cardId': cardId,
        'known': known,
      };
}

/// The classifier could not give an answer: the recognition service is down,
/// too slow or answered with an error. `POST /api/identify` turns this into a
/// 503 so the app can ask the user to try again.
class ClassifierUnavailable implements Exception {
  const ClassifierUnavailable(this.reason);

  /// For the server log only; never sent to the client.
  final String reason;

  @override
  String toString() => 'ClassifierUnavailable: $reason';
}

typedef ImageClassifier = Future<Classification> Function(
    Uint8List bytes, String contentType);

/// Stores a signed-in user's scan and returns its id (Story #55). [email]
/// comes from the verified token.
typedef SaveScan = Future<int> Function({
  required String email,
  required Uint8List image,
  required String contentType,
  required Classification result,
});

/// Fallback when no classifier is passed (tests). server.dart passes
/// [cardMatcherClassifier] from card_matcher.dart instead (Story #53).
Future<Classification> unclassified(Uint8List bytes, String contentType) async =>
    const Classification(label: 'unclassified', confidence: 0);

/// Limits how often one client can identify cards without logging in
/// (Story #48). A fixed window per client key, kept in memory.
class GuestRateLimiter {
  GuestRateLimiter({
    this.maxRequests = 10,
    this.window = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final int maxRequests;
  final Duration window;
  final DateTime Function() _now;
  final _windows = <String, ({DateTime start, int count})>{};

  /// Counts one request from [clientKey]; false when it is over the limit.
  bool allow(String clientKey) {
    final now = _now();
    // Forget finished windows so the map can't grow without bound.
    _windows.removeWhere((_, w) => now.difference(w.start) >= window);
    final current = _windows[clientKey];
    if (current == null) {
      _windows[clientKey] = (start: now, count: 1);
      return true;
    }
    if (current.count >= maxRequests) return false;
    _windows[clientKey] = (start: current.start, count: current.count + 1);
    return true;
  }
}

/// `POST /api/identify`: takes one image in the multipart field "image",
/// validates it and returns a structured identification result.
///
/// A token is optional so guests can scan (Story #48), but a token that is
/// sent must be valid. Guest requests are limited by [guestLimiter].
///
/// The client's filename is never used, so nothing the client sends can choose
/// a path on the server. With [saveScan] a signed-in user's scan is stored
/// after it is identified; if that fails the card is still returned, with a
/// null `scanId` (Story #55). Guest scans are only held in memory.
Future<Response> handleIdentify(
  Request request,
  SecretKey jwtSecret, {
  int maxImageBytes = defaultMaxImageBytes,
  ImageClassifier classify = unclassified,
  SaveScan? saveScan,
  GuestRateLimiter? guestLimiter,
  Future<double?> Function()? confidenceThreshold,
}) async {
  final authHeader = request.headers['authorization'];
  String? email; // stays null for a guest
  if (authHeader == null) {
    if (guestLimiter != null && !guestLimiter.allow(_clientKey(request))) {
      return _error(429, 'RATE_LIMITED',
          'Too many scans. Please wait a minute, or log in to keep scanning.');
    }
  } else {
    if (!authHeader.startsWith('Bearer ')) {
      return _error(401, 'AUTH_INVALID', 'The bearer token is invalid or expired.');
    }
    try {
      final payload = JWT.verify(authHeader.substring(7), jwtSecret).payload;
      final claim = payload is Map ? payload['email'] : null;
      if (claim is String) email = claim;
    } on JWTException {
      return _error(401, 'AUTH_INVALID', 'The bearer token is invalid or expired.');
    }
  }

  final maxBodyBytes = maxImageBytes + _multipartOverheadBytes;
  final contentLength = request.contentLength;
  if (contentLength != null && contentLength > maxBodyBytes) {
    return _tooLarge(maxImageBytes);
  }

  final boundary = _multipartBoundary(request.headers['content-type']);
  if (boundary == null) {
    return _error(415, 'UNSUPPORTED_MEDIA_TYPE',
        'Send the image as multipart/form-data.');
  }

  Uint8List? image;
  String? declaredType;
  try {
    final parts = MimeMultipartTransformer(boundary)
        .bind(_limitBytes(request.read(), maxBodyBytes));
    await for (final part in parts) {
      final disposition = part.headers['content-disposition'];
      final name = disposition == null
          ? null
          : HeaderValue.parse(disposition).parameters['name'];
      if (name != 'image' || image != null) {
        return _error(400, 'INVALID_UPLOAD',
            'Send exactly one multipart field named "image".');
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in part) {
        builder.add(chunk);
        if (builder.length > maxImageBytes) return _tooLarge(maxImageBytes);
      }
      image = builder.takeBytes();
      declaredType = part.headers['content-type'];
    }
  } on _BodyTooLarge {
    return _tooLarge(maxImageBytes);
  } on MimeMultipartException {
    return _error(400, 'INVALID_UPLOAD', 'The multipart body is malformed.');
  }

  if (image == null || image.isEmpty) {
    return _error(400, 'IMAGE_REQUIRED', 'Multipart field "image" is required.');
  }

  final detectedType = detectImageType(image);
  if (detectedType == null || _mimeType(declaredType) != detectedType) {
    return _error(415, 'INVALID_FILE',
        'Only JPEG, PNG and WebP images are supported.');
  }

  final Classification result;
  try {
    result = await classify(image, detectedType);
  } on ClassifierUnavailable catch (e) {
    stderr.writeln('identify: $e');
    return _unavailable();
  } catch (e) {
    // A classifier bug must not crash the request either.
    stderr.writeln('identify: classifier failed: $e');
    return _unavailable();
  }

  int? scanId;
  if (saveScan != null && email != null) {
    try {
      scanId = await saveScan(
          email: email, image: image, contentType: detectedType, result: result);
    } catch (e) {
      // The user still gets their card; the details are for the log only.
      stderr.writeln('identify: scan not saved: $e');
    }
  }
  double? threshold;
  try {
    threshold = await confidenceThreshold?.call();
  } catch (e) {
    stderr.writeln('identify: threshold not read: $e');
  }
  return _json(200, {
    'success': true,
    'data': {
      'id': _newId(),
      'scanId': scanId,
      'contentType': detectedType,
      'sizeBytes': image.length,
      'result': {
        ...result.toJson(),
        'lowConfidence':
            result.confidence < (threshold ?? defaultConfidenceThreshold),
      },
    },
  });
}

/// Identifies JPEG, PNG and WebP from their leading bytes, so a renamed or
/// mislabelled file can't get through on its declared type alone.
String? detectImageType(List<int> bytes) {
  bool startsWith(List<int> signature, [int offset = 0]) {
    if (bytes.length < offset + signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[offset + i] != signature[i]) return false;
    }
    return true;
  }

  if (startsWith([0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (startsWith([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return 'image/png';
  }
  if (startsWith(ascii.encode('RIFF')) && startsWith(ascii.encode('WEBP'), 8)) {
    return 'image/webp';
  }
  return null;
}

/// The caller's IP address, used to rate limit guests. Requests built in
/// tests have no connection, so they share one key.
String _clientKey(Request request) {
  final info = request.context['shelf.io.connection_info'];
  return info is HttpConnectionInfo ? info.remoteAddress.address : 'unknown';
}

String? _multipartBoundary(String? contentType) {
  if (contentType == null) return null;
  try {
    final mediaType = MediaType.parse(contentType);
    if (mediaType.mimeType != 'multipart/form-data') return null;
    final boundary = mediaType.parameters['boundary'];
    return boundary == null || boundary.isEmpty ? null : boundary;
  } on FormatException {
    return null;
  }
}

String? _mimeType(String? contentType) {
  if (contentType == null) return null;
  try {
    return MediaType.parse(contentType).mimeType;
  } on FormatException {
    return null;
  }
}

class _BodyTooLarge implements Exception {
  const _BodyTooLarge();
}

/// Stops reading the request as soon as it passes [maxBytes], so a client
/// that lies about (or omits) Content-Length can't make the server buffer more.
Stream<List<int>> _limitBytes(Stream<List<int>> body, int maxBytes) async* {
  var total = 0;
  await for (final chunk in body) {
    total += chunk.length;
    if (total > maxBytes) throw const _BodyTooLarge();
    yield chunk;
  }
}

final _random = Random.secure();

String _newId() {
  final bytes = List<int>.generate(12, (_) => _random.nextInt(256));
  return 'identification-${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
}

Response _unavailable() => _error(503, 'CARD_MATCHER_UNAVAILABLE',
    'Card recognition is unavailable right now. Please try again in a moment.');

Response _tooLarge(int maxImageBytes) => _error(413, 'FILE_TOO_LARGE',
    'Image must be at most ${maxImageBytes ~/ (1024 * 1024)} MB.');

Response _error(int status, String code, String message) => _json(status, {
      'success': false,
      'error': {'code': code, 'message': message},
    });

Response _json(int status, Map<String, dynamic> body) => Response(
      status,
      body: jsonEncode(body),
      headers: {'content-type': 'application/json'},
    );
