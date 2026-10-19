import 'dart:convert';
import 'dart:io' show HeaderValue;
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http_parser/http_parser.dart';
import 'package:mime/mime.dart';
import 'package:shelf/shelf.dart';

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
  });

  final String label;
  final double confidence;
  final String? modelVersion;

  Map<String, dynamic> toJson() => {
        'label': label,
        'confidence': confidence,
        'modelVersion': modelVersion,
      };
}

typedef ImageClassifier = Future<Classification> Function(
    Uint8List bytes, String contentType);

/// Placeholder until the trained model from ml-object-classifier is served.
Future<Classification> unclassified(Uint8List bytes, String contentType) async =>
    const Classification(label: 'unclassified', confidence: 0);

/// `POST /api/identify`: takes one image in the multipart field "image",
/// validates it and returns a structured identification result.
///
/// The image is only held in memory and the client's filename is never used,
/// so nothing the client sends can choose a path on the server.
Future<Response> handleIdentify(
  Request request,
  SecretKey jwtSecret, {
  int maxImageBytes = defaultMaxImageBytes,
  ImageClassifier classify = unclassified,
}) async {
  final authHeader = request.headers['authorization'];
  if (authHeader == null || !authHeader.startsWith('Bearer ')) {
    return _error(401, 'AUTH_REQUIRED', 'A bearer token is required.');
  }
  try {
    JWT.verify(authHeader.substring(7), jwtSecret);
  } on JWTException {
    return _error(401, 'AUTH_INVALID', 'The bearer token is invalid or expired.');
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

  final result = await classify(image, detectedType);
  return _json(200, {
    'success': true,
    'data': {
      'id': _newId(),
      'contentType': detectedType,
      'sizeBytes': image.length,
      'result': result.toJson(),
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
