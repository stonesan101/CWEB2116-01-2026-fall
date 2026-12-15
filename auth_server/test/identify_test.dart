import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/identify.dart';

final _secret = SecretKey('test-secret');
final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
final _png = Uint8List.fromList(
    [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0]);

String _token({Duration expiresIn = const Duration(hours: 1)}) =>
    JWT({'email': 'ash@example.com'}).sign(_secret, expiresIn: expiresIn);

/// Builds a real multipart body with package:http, as the app does.
Future<Request> _upload({
  List<http.MultipartFile>? files,
  Map<String, String> fields = const {},
  String? token,
  bool guest = false,
}) async {
  final multipart = http.MultipartRequest(
      'POST', Uri.parse('http://localhost/api/identify'))
    ..fields.addAll(fields)
    ..files.addAll(files ?? [_file(_jpeg, 'image/jpeg')]);
  final body = await multipart.finalize().toBytes();
  return Request(
    'POST',
    Uri.parse('http://localhost/api/identify'),
    headers: {
      ...multipart.headers,
      'content-length': '${body.length}',
      if (!guest) 'authorization': 'Bearer ${token ?? _token()}',
    },
    body: body,
  );
}

http.MultipartFile _file(Uint8List bytes, String type,
        {String field = 'image', String filename = 'capture.jpg'}) =>
    http.MultipartFile.fromBytes(field, bytes,
        filename: filename, contentType: MediaType.parse(type));

Future<(int, Map<String, dynamic>)> _send(Request request,
    {int maxImageBytes = defaultMaxImageBytes}) async {
  final response =
      await handleIdentify(request, _secret, maxImageBytes: maxImageBytes);
  final body = jsonDecode(await response.readAsString()) as Map<String, dynamic>;
  return (response.statusCode, body);
}

String? _errorCode(Map<String, dynamic> body) =>
    (body['error'] as Map<String, dynamic>?)?['code'] as String?;

void main() {
  test('accepts a JPEG and returns a structured result', () async {
    final (status, body) = await _send(await _upload());

    expect(status, 200);
    expect(body['success'], isTrue);
    final data = body['data'] as Map<String, dynamic>;
    expect(data['id'], startsWith('identification-'));
    expect(data['contentType'], 'image/jpeg');
    expect(data['sizeBytes'], _jpeg.length);
    expect(data['result'], {
      'label': 'unclassified',
      'confidence': 0,
      'modelVersion': null,
      'cardId': null,
      'known': false,
      'lowConfidence': true, // 0 is below the 0.7 default (Story #58)
    });
  });

  test('accepts a PNG', () async {
    final (status, body) = await _send(
        await _upload(files: [_file(_png, 'image/png', filename: 'a.png')]));
    expect(status, 200);
    expect((body['data'] as Map)['contentType'], 'image/png');
  });

  test('passes the image to the classifier', () async {
    Uint8List? seen;
    final response = await handleIdentify(await _upload(), _secret,
        classify: (bytes, type) async {
      seen = bytes;
      return const Classification(
          label: 'pikachu', confidence: 0.9, modelVersion: 'v0.1.0');
    });
    final body = jsonDecode(await response.readAsString());
    expect(seen, _jpeg);
    expect(body['data']['result']['label'], 'pikachu');
  });

  test('ignores a path-traversal filename and writes nothing to disk', () async {
    final filename = '../../../evil.jpg';
    final before = Directory.current.parent.listSync().map((e) => e.path).toSet();

    final (status, body) = await _send(await _upload(
        files: [_file(_jpeg, 'image/jpeg', filename: filename)]));

    expect(status, 200);
    expect(jsonEncode(body), isNot(contains('evil')));
    final after = Directory.current.parent.listSync().map((e) => e.path).toSet();
    expect(after, before);
  });

  // Story #48: guests can scan without logging in.
  test('identifies an image for a guest with no token', () async {
    final (status, body) = await _send(await _upload(guest: true));
    expect(status, 200);
    expect(body['success'], isTrue);
  });

  test('still checks the upload for a guest', () async {
    final request = Request('POST', Uri.parse('http://localhost/api/identify'));
    final (status, body) = await _send(request);
    expect(status, 415);
    expect(_errorCode(body), 'UNSUPPORTED_MEDIA_TYPE');
  });

  test('rate limits guests', () async {
    final limiter = GuestRateLimiter(maxRequests: 2);
    Future<int> scan({bool guest = true}) async {
      final response = await handleIdentify(await _upload(guest: guest), _secret,
          guestLimiter: limiter);
      return response.statusCode;
    }

    expect(await scan(), 200);
    expect(await scan(), 200);
    final response = await handleIdentify(await _upload(guest: true), _secret,
        guestLimiter: limiter);
    expect(response.statusCode, 429);
    final body = jsonDecode(await response.readAsString());
    expect(_errorCode(body), 'RATE_LIMITED');

    // Signed-in users are not limited.
    expect(await scan(guest: false), 200);
  });

  test('guest limit resets after the window', () {
    var now = DateTime(2026, 11, 28, 12);
    final limiter = GuestRateLimiter(maxRequests: 1, clock: () => now);

    expect(limiter.allow('1.2.3.4'), isTrue);
    expect(limiter.allow('1.2.3.4'), isFalse);
    expect(limiter.allow('5.6.7.8'), isTrue, reason: 'each client has its own limit');

    now = now.add(const Duration(minutes: 1));
    expect(limiter.allow('1.2.3.4'), isTrue);
  });

  test('rejects an authorization header that is not a bearer token', () async {
    final upload = await _upload(guest: true);
    final request = upload.change(headers: {'authorization': 'Basic abc'});
    final (status, body) = await _send(request);
    expect(status, 401);
    expect(_errorCode(body), 'AUTH_INVALID');
  });

  test('rejects an invalid token', () async {
    final (status, body) = await _send(await _upload(token: 'not-a-jwt'));
    expect(status, 401);
    expect(_errorCode(body), 'AUTH_INVALID');
  });

  test('rejects an expired token', () async {
    final expired = _token(expiresIn: const Duration(seconds: -1));
    final (status, body) = await _send(await _upload(token: expired));
    expect(status, 401);
    expect(_errorCode(body), 'AUTH_INVALID');
  });

  test('rejects a body that is not multipart', () async {
    final request = Request('POST', Uri.parse('http://localhost/api/identify'),
        headers: {
          'authorization': 'Bearer ${_token()}',
          'content-type': 'image/jpeg',
        },
        body: _jpeg);
    final (status, body) = await _send(request);
    expect(status, 415);
    expect(_errorCode(body), 'UNSUPPORTED_MEDIA_TYPE');
  });

  test('requires the image field', () async {
    final (status, body) =
        await _send(await _upload(files: [], fields: {'note': 'hi'}));
    expect(status, 400);
    expect(_errorCode(body), 'INVALID_UPLOAD');
  });

  test('rejects a request with no parts', () async {
    final (status, body) = await _send(await _upload(files: []));
    expect(status, 400);
    expect(_errorCode(body), 'IMAGE_REQUIRED');
  });

  test('rejects more than one image', () async {
    final (status, body) = await _send(await _upload(
        files: [_file(_jpeg, 'image/jpeg'), _file(_jpeg, 'image/jpeg')]));
    expect(status, 400);
    expect(_errorCode(body), 'INVALID_UPLOAD');
  });

  test('rejects a file that is not an image', () async {
    final text = Uint8List.fromList(utf8.encode('<?php echo 1; ?>'));
    final (status, body) = await _send(await _upload(
        files: [_file(text, 'image/jpeg', filename: '../../evil.php')]));
    expect(status, 415);
    expect(_errorCode(body), 'INVALID_FILE');
  });

  test('rejects an image whose declared type does not match', () async {
    final (status, body) =
        await _send(await _upload(files: [_file(_png, 'image/jpeg')]));
    expect(status, 415);
    expect(_errorCode(body), 'INVALID_FILE');
  });

  test('rejects an image over the size limit', () async {
    final big = Uint8List(2048)..setAll(0, _jpeg);
    final (status, body) = await _send(await _upload(
        files: [_file(big, 'image/jpeg')]), maxImageBytes: 1024);
    expect(status, 413);
    expect(_errorCode(body), 'FILE_TOO_LARGE');
  });

  test('rejects a body over the limit even without Content-Length', () async {
    final big = Uint8List(64 * 1024)..setAll(0, _jpeg);
    final request = await _upload(files: [_file(big, 'image/jpeg')]);
    final withoutLength = Request('POST', request.requestedUri,
        headers: Map.of(request.headers)..remove('content-length'),
        body: request.read());
    final (status, body) = await _send(withoutLength, maxImageBytes: 1024);
    expect(status, 413);
    expect(_errorCode(body), 'FILE_TOO_LARGE');
  });

  test('detects image types from their bytes', () {
    expect(detectImageType(_jpeg), 'image/jpeg');
    expect(detectImageType(_png), 'image/png');
    expect(
        detectImageType([...ascii.encode('RIFF'), 0, 0, 0, 0, ...ascii.encode('WEBP')]),
        'image/webp');
    expect(detectImageType(utf8.encode('GIF89a')), isNull);
    expect(detectImageType([]), isNull);
  });
}
