import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_application_1/services/identify_api.dart';

final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);

const _okBody = {
  'success': true,
  'data': {
    'id': 'identification-1',
    'contentType': 'image/jpeg',
    'sizeBytes': 8,
    'result': {'label': 'pikachu', 'confidence': 0.87, 'modelVersion': null, 'cardId': 'sv03.5-025', 'known': true},
  },
};

IdentifyApi _api(MockClientHandler handler, {String? token = 'jwt'}) =>
    IdentifyApi(
      baseUrl: Uri.parse('http://localhost:8080'),
      tokenProvider: () async => token,
      client: MockClient(handler),
    );

void main() {
  test('uploads the photo as multipart with the bearer token', () async {
    late http.Request sent;
    final api = _api((request) async {
      sent = request;
      return http.Response(jsonEncode(_okBody), 200);
    });

    final result = await api.identify(_jpeg);

    expect(sent.method, 'POST');
    expect(sent.url.toString(), 'http://localhost:8080/api/identify');
    expect(sent.headers['Authorization'], 'Bearer jwt');
    expect(sent.headers['content-type'], startsWith('multipart/form-data'));
    expect(latin1.decode(sent.bodyBytes), contains('name="image"'));
    expect(latin1.decode(sent.bodyBytes), contains('content-type: image/jpeg'));
    expect(result.label, 'pikachu');
    expect(result.confidence, 0.87);
  });

  // Story #48: guests can scan without logging in.
  test('uploads without an Authorization header for a guest', () async {
    for (final token in [null, '']) {
      late http.Request sent;
      final api = _api((request) async {
        sent = request;
        return http.Response(jsonEncode(_okBody), 200);
      }, token: token);

      final result = await api.identify(_jpeg);

      expect(sent.headers.containsKey('Authorization'), isFalse);
      expect(result.label, 'pikachu');
    }
  });

  test('shows the server message when guests scan too often', () async {
    final api = _api((_) async => http.Response(
        jsonEncode({
          'success': false,
          'error': {
            'code': 'RATE_LIMITED',
            'message': 'Too many scans. Please wait a minute, or log in to keep scanning.',
          },
        }),
        429), token: null);

    await expectLater(
        api.identify(_jpeg),
        throwsA(isA<IdentifyApiException>()
            .having((e) => e.statusCode, 'statusCode', 429)
            .having((e) => e.message, 'message', startsWith('Too many scans'))));
  });

  test('rejects bytes that are not an image before uploading', () async {
    final api = _api((_) async => fail('should not upload'));
    await expectLater(api.identify(Uint8List.fromList(utf8.encode('hello'))),
        throwsA(isA<IdentifyApiException>()));
  });

  test('rejects a photo over the size limit before uploading', () async {
    final api = IdentifyApi(
      baseUrl: Uri.parse('http://localhost:8080'),
      tokenProvider: () async => 'jwt',
      client: MockClient((_) async => fail('should not upload')),
      maxBytes: 4,
    );
    await expectLater(api.identify(_jpeg), throwsA(isA<IdentifyApiException>()));
  });

  test('surfaces the server error message', () async {
    final api = _api((_) async => http.Response(
        jsonEncode({
          'success': false,
          'error': {'code': 'FILE_TOO_LARGE', 'message': 'Image must be at most 5 MB.'},
        }),
        413));
    await expectLater(
        api.identify(_jpeg),
        throwsA(isA<IdentifyApiException>()
            .having((e) => e.message, 'message', 'Image must be at most 5 MB.')
            .having((e) => e.statusCode, 'statusCode', 413)));
  });

  test('treats a 401 as an expired session', () async {
    final api = _api((_) async => http.Response('{"success":false}', 401));
    await expectLater(api.identify(_jpeg),
        throwsA(isA<IdentifyApiException>().having((e) => e.isAuthError, 'isAuthError', isTrue)));
  });

  test('handles a network failure', () async {
    final api = _api((_) async => throw http.ClientException('offline'));
    await expectLater(
        api.identify(_jpeg),
        throwsA(isA<IdentifyApiException>()
            .having((e) => e.message, 'message', contains('Could not reach'))));
  });

  test('handles a timeout', () async {
    final api = IdentifyApi(
      baseUrl: Uri.parse('http://localhost:8080'),
      tokenProvider: () async => 'jwt',
      client: MockClient((_) => Future.delayed(
          const Duration(seconds: 1), () => http.Response('{}', 200))),
      timeout: const Duration(milliseconds: 10),
    );
    await expectLater(
        api.identify(_jpeg),
        throwsA(isA<IdentifyApiException>()
            .having((e) => e.message, 'message', contains('too long'))));
  });

  test('handles a response that is not JSON', () async {
    final api = _api((_) async => http.Response('<html>', 200));
    await expectLater(api.identify(_jpeg), throwsA(isA<IdentifyApiException>()));
  });

  test('handles JSON with the wrong shape', () async {
    final api = _api((_) async =>
        http.Response(jsonEncode({'success': true, 'data': {'id': 1}}), 200));
    await expectLater(api.identify(_jpeg), throwsA(isA<IdentifyApiException>()));
  });

  test('maps the response to display-only fields for the Result screen', () {
    final result = IdentifyResult.fromJson(_okBody).toScanResult();
    expect(result.displayName, 'pikachu');
    expect(result.confidencePercent, 87);
    expect(result.category, 'Pokémon Card');
    expect(result.description, isNot(contains('identification-1')));
  });

  test('shows the stub label as an unknown card', () {
    const stub = IdentifyResult(id: 'x', label: 'unclassified', confidence: 0);
    expect(stub.toScanResult().displayName, 'Unknown card');
  });

  // Story #53 (AC5, AC7, AC8): the real card match from the trained model.
  group('card matches', () {
    Map<String, dynamic> body(Map<String, dynamic> result) => {
          'success': true,
          'data': {
            'id': 'identification-2',
            'contentType': 'image/jpeg',
            'sizeBytes': 8,
            'result': result,
          },
        };

    test('parses cardId, known and modelVersion', () {
      final parsed = IdentifyResult.fromJson(body({
        'label': 'Pikachu',
        'confidence': 0.97,
        'modelVersion': 'card-matcher-v0.3.0',
        'cardId': 'sv03.5-025',
        'known': true,
      }));
      expect(parsed.cardId, 'sv03.5-025');
      expect(parsed.known, isTrue);
      expect(parsed.modelVersion, 'card-matcher-v0.3.0');

      final scan = parsed.toScanResult();
      expect(scan.cardId, 'sv03.5-025');
      expect(scan.known, isTrue);
      expect(scan.displayName, 'Pikachu');
      expect(scan.confidencePercent, 97);
    });

    test('an unknown match is not recognised and never shows "unclassified"', () {
      for (final result in [
        {'label': 'unknown', 'confidence': 0.6, 'modelVersion': 'v', 'cardId': 'sv03.5-025', 'known': false},
        {'label': 'unclassified', 'confidence': 0, 'modelVersion': null, 'cardId': null, 'known': false},
        {'label': 'unclassified', 'confidence': 0, 'modelVersion': null},
      ]) {
        final scan = IdentifyResult.fromJson(body(result)).toScanResult();
        expect(scan.known, isFalse, reason: '$result');
        expect(scan.cardId, isNull, reason: 'no card lookup for $result');
        expect(scan.displayName.toLowerCase(), isNot(contains('unclassified')));
      }
    });

    test('rejects a cardId or known of the wrong type', () {
      for (final result in [
        {'label': 'x', 'confidence': 0.9, 'cardId': 5, 'known': true},
        {'label': 'x', 'confidence': 0.9, 'cardId': 'sv03.5-025', 'known': 'yes'},
      ]) {
        expect(() => IdentifyResult.fromJson(body(result)), throwsFormatException);
      }
    });

    test('a 503 (recognition down) shows the server message', () async {
      final api = _api((_) async => http.Response(
          jsonEncode({
            'success': false,
            'error': {
              'code': 'CARD_MATCHER_UNAVAILABLE',
              'message': 'Card recognition is unavailable right now. Please try again in a moment.',
            },
          }),
          503));
      await expectLater(
          api.identify(_jpeg),
          throwsA(isA<IdentifyApiException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.message, 'message', contains('unavailable right now'))));
    });
  });
}
