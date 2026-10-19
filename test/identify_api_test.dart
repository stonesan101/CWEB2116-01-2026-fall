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
    'result': {'label': 'pikachu', 'confidence': 0.87, 'modelVersion': null},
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

  test('does not upload without a token', () async {
    var called = false;
    final api = _api((_) async {
      called = true;
      return http.Response('', 200);
    }, token: null);

    await expectLater(api.identify(_jpeg),
        throwsA(isA<IdentifyApiException>().having((e) => e.isAuthError, 'isAuthError', isTrue)));
    expect(called, isFalse);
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
}
