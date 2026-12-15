import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../models/scan_result.dart';

/// What `POST /api/identify` decided about an uploaded image.
class IdentifyResult {
  const IdentifyResult({
    required this.id,
    required this.label,
    required this.confidence,
    this.scanId,
    this.cardId,
    this.known = false,
    this.modelVersion,
    this.lowConfidence = false,
  });

  final String id;
  final String label;
  final double confidence;

  /// The saved scan, or null when the server didn't save it (Story #55).
  final int? scanId;

  /// TCGdex id of the best match (Story #53).
  final String? cardId;

  /// Whether the match scored above the model's unknown threshold. Missing
  /// means false, so the app never claims a match the server didn't make.
  final bool known;
  final String? modelVersion;

  /// Below the active model's confidence threshold (Story #58).
  final bool lowConfidence;

  factory IdentifyResult.fromJson(Map<String, dynamic> json) {
    final data = json['data'];
    final result = data is Map<String, dynamic> ? data['result'] : null;
    if (data is! Map<String, dynamic> ||
        result is! Map<String, dynamic> ||
        data['id'] is! String ||
        (data['scanId'] != null && data['scanId'] is! int) ||
        result['label'] is! String ||
        result['confidence'] is! num ||
        (result['cardId'] != null && result['cardId'] is! String) ||
        (result['known'] != null && result['known'] is! bool) ||
        (result['modelVersion'] != null && result['modelVersion'] is! String) ||
        (result['lowConfidence'] != null && result['lowConfidence'] is! bool)) {
      throw const FormatException('The identify response has an invalid shape.');
    }
    return IdentifyResult(
      id: data['id'] as String,
      scanId: data['scanId'] as int?,
      label: result['label'] as String,
      confidence: (result['confidence'] as num).toDouble(),
      cardId: result['cardId'] as String?,
      known: result['known'] as bool? ?? false,
      modelVersion: result['modelVersion'] as String?,
      lowConfidence: result['lowConfidence'] as bool? ?? false,
    );
  }

  /// The display-only fields for the Result screen. The server's [id] stays
  /// in the API layer.
  ScanResult toScanResult() {
    final recognised = known && cardId != null && cardId!.isNotEmpty;
    return ScanResult(
      objectName: recognised ? label : 'Unknown card',
      confidence: confidence,
      category: 'Pokémon Card',
      description: '',
      cardId: recognised ? cardId : null,
      known: recognised,
      lowConfidence: lowConfidence,
    );
  }
}

class IdentifyApiException implements Exception {
  const IdentifyApiException(this.message, {this.statusCode});

  /// Safe to show to the user.
  final String message;
  final int? statusCode;

  bool get isAuthError => statusCode == 401;

  @override
  String toString() => message;
}

/// Uploads a captured image to the backend for identification.
class IdentifyApi {
  IdentifyApi({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? client,
    this.maxBytes = 5 * 1024 * 1024,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  final Uri baseUrl;
  final Future<String?> Function() tokenProvider;
  final http.Client _client;
  final int maxBytes;
  final Duration timeout;

  /// Uploads [bytes]. With [asGuest] no token is sent, even when one is
  /// saved, so the scan is identified but never saved on the server.
  Future<IdentifyResult> identify(Uint8List bytes, {bool asGuest = false}) async {
    if (bytes.isEmpty) {
      throw const IdentifyApiException('The photo is empty. Please retake it.');
    }
    if (bytes.length > maxBytes) {
      throw const IdentifyApiException('The photo is too large to upload.');
    }
    final type = _imageType(bytes);
    if (type == null) {
      throw const IdentifyApiException('Only JPEG, PNG and WebP photos can be uploaded.');
    }

    // Guests scan without a token (Story #48); signed-in users send theirs.
    // [asGuest] leaves out a saved token the server already rejected (#100).
    final token = asGuest ? null : await tokenProvider();
    final request = http.MultipartRequest('POST', baseUrl.resolve('/api/identify'));
    if (token != null && token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    request.files.add(http.MultipartFile.fromBytes(
        'image',
        bytes,
        filename: 'capture.${type.subtype}',
        contentType: type,
      ));

    final http.Response response;
    try {
      response = await http.Response.fromStream(
          await _client.send(request).timeout(timeout));
    } on TimeoutException {
      throw const IdentifyApiException('The server took too long to respond.');
    } on http.ClientException {
      throw const IdentifyApiException(
          'Could not reach the server. Check your connection.');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw IdentifyApiException('The server returned an invalid response.',
          statusCode: response.statusCode);
    }

    if (response.statusCode != 200) {
      if (response.statusCode == 401) {
        throw const IdentifyApiException(
            'Your session has expired. Please log in again.',
            statusCode: 401);
      }
      final error = decoded is Map<String, dynamic> ? decoded['error'] : null;
      final message = error is Map<String, dynamic> ? error['message'] : null;
      throw IdentifyApiException(
        message is String ? message : 'The photo could not be uploaded.',
        statusCode: response.statusCode,
      );
    }

    if (decoded is! Map<String, dynamic> || decoded['success'] != true) {
      throw const IdentifyApiException('The server returned an invalid response.');
    }
    try {
      return IdentifyResult.fromJson(decoded);
    } on FormatException {
      throw const IdentifyApiException('The server returned an invalid response.');
    }
  }

  static MediaType? _imageType(Uint8List bytes) {
    bool startsWith(List<int> signature, [int offset = 0]) {
      if (bytes.length < offset + signature.length) return false;
      for (var i = 0; i < signature.length; i++) {
        if (bytes[offset + i] != signature[i]) return false;
      }
      return true;
    }

    if (startsWith([0xFF, 0xD8, 0xFF])) return MediaType('image', 'jpeg');
    if (startsWith([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
      return MediaType('image', 'png');
    }
    if (startsWith(ascii.encode('RIFF')) && startsWith(ascii.encode('WEBP'), 8)) {
      return MediaType('image', 'webp');
    }
    return null;
  }
}
