// Story #53: auth_server calls the card-recognition service (AC5, AC6).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_parser/http_parser.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/card_matcher.dart';
import '../bin/health.dart';
import '../bin/identify.dart';

final _secret = SecretKey('test-secret');
final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
final _matcherUrl = Uri.parse('http://matcher.test:8765');

const _knownBody = {
  'cardId': 'sv03.5-025',
  'name': 'Pikachu',
  'score': 0.97,
  'known': true,
  'modelVersion': 'card-matcher-v0.3.0',
  'candidates': [
    {'cardId': 'sv03.5-025', 'name': 'Pikachu', 'score': 0.97},
  ],
};

Future<Request> _upload({String? token, Uint8List? bytes, String type = 'image/jpeg'}) async {
  final multipart = http.MultipartRequest(
      'POST', Uri.parse('http://localhost/api/identify'))
    ..files.add(http.MultipartFile.fromBytes('image', bytes ?? _jpeg,
        filename: 'capture.jpg', contentType: MediaType.parse(type)));
  final body = await multipart.finalize().toBytes();
  return Request('POST', Uri.parse('http://localhost/api/identify'),
      headers: {
        ...multipart.headers,
        'content-length': '${body.length}',
        if (token != '') 'authorization': 'Bearer ${token ?? JWT({'email': 'ash@example.com'}).sign(_secret)}',
      },
      body: body);
}

/// A fake recognition service that records every request it gets.
class FakeMatcher {
  FakeMatcher(this.respond);

  final Future<http.Response> Function(http.Request request) respond;
  final requests = <http.Request>[];

  http.Client get client => MockClient((request) {
        requests.add(request);
        return respond(request);
      });
}

Future<(int, Map<String, dynamic>)> _identifyWith(FakeMatcher matcher,
    {Request? request, Duration timeout = const Duration(seconds: 2)}) async {
  final classify = cardMatcherClassifier(_matcherUrl,
      client: matcher.client, timeout: timeout);
  final response =
      await handleIdentify(request ?? await _upload(), _secret, classify: classify);
  return (
    response.statusCode,
    jsonDecode(await response.readAsString()) as Map<String, dynamic>
  );
}

String? _code(Map<String, dynamic> body) =>
    (body['error'] as Map<String, dynamic>?)?['code'] as String?;

void main() {
  group('AC5 the classifier calls the service', () {
    test('posts the image to CARD_MATCHER_URL/identify', () async {
      final matcher =
          FakeMatcher((_) async => http.Response(jsonEncode(_knownBody), 200));
      await _identifyWith(matcher);

      expect(matcher.requests, hasLength(1));
      final sent = matcher.requests.single;
      expect(sent.method, 'POST');
      expect(sent.url.toString(), 'http://matcher.test:8765/identify');
      expect(sent.headers['content-type'], 'image/jpeg');
      expect(sent.bodyBytes, _jpeg);
    });

    test('maps a known match to label, confidence, cardId, known and modelVersion',
        () async {
      final classify = cardMatcherClassifier(_matcherUrl,
          client: FakeMatcher(
                  (_) async => http.Response(jsonEncode(_knownBody), 200))
              .client);
      final result = await classify(_jpeg, 'image/jpeg');

      expect(result.label, 'Pikachu');
      expect(result.confidence, 0.97);
      expect(result.cardId, 'sv03.5-025');
      expect(result.known, isTrue);
      expect(result.modelVersion, 'card-matcher-v0.3.0');
    });

    test('maps an unknown match to label "unknown" and known false', () async {
      final body = {..._knownBody, 'score': 0.61, 'known': false};
      final classify = cardMatcherClassifier(_matcherUrl,
          client:
              FakeMatcher((_) async => http.Response(jsonEncode(body), 200))
                  .client);
      final result = await classify(_jpeg, 'image/jpeg');

      expect(result.label, 'unknown');
      expect(result.known, isFalse);
      expect(result.confidence, 0.61);
      expect(result.cardId, 'sv03.5-025', reason: 'best guess is kept');
    });

    test('handleIdentify adds cardId and known and fills modelVersion', () async {
      final (status, body) = await _identifyWith(FakeMatcher(
          (_) async => http.Response(jsonEncode(_knownBody), 200)));

      expect(status, 200);
      expect(body['success'], isTrue);
      final data = body['data'] as Map<String, dynamic>;
      expect(data['id'], startsWith('identification-'));
      expect(data['contentType'], 'image/jpeg');
      expect(data['result'], {
        'label': 'Pikachu',
        'confidence': 0.97,
        'modelVersion': 'card-matcher-v0.3.0',
        'cardId': 'sv03.5-025',
        'known': true,
        'lowConfidence': false,
      });
    });

    test('#73 a Mega Evolution card id goes through unchanged', () async {
      final (status, body) = await _identifyWith(FakeMatcher((_) async =>
          http.Response(
              jsonEncode({
                'cardId': 'me01-003',
                'name': 'Mega Venusaur ex',
                'score': 0.95,
                'known': true,
                'modelVersion': 'card-matcher-v0.4.0',
              }),
              200)));

      expect(status, 200);
      expect((body['data'] as Map<String, dynamic>)['result'], {
        'label': 'Mega Venusaur ex',
        'confidence': 0.95,
        'modelVersion': 'card-matcher-v0.4.0',
        'cardId': 'me01-003',
        'known': true,
        'lowConfidence': false, // 0.95 is above the 0.7 default (Story #58)
      });
    });

    test('CARD_MATCHER_URL is read from the environment', () {
      expect(cardMatcherUrlFromEnv({'CARD_MATCHER_URL': 'http://10.0.0.5:9000'}),
          Uri.parse('http://10.0.0.5:9000'));
      expect(cardMatcherUrlFromEnv({}), Uri.parse('http://127.0.0.1:8765'));
      expect(cardMatcherUrlFromEnv({'CARD_MATCHER_URL': '  '}),
          Uri.parse('http://127.0.0.1:8765'));
      expect(() => cardMatcherUrlFromEnv({'CARD_MATCHER_URL': 'not a url'}),
          throwsFormatException);
    });

    test('server.dart wires the card matcher instead of the placeholder', () {
      final source = File('${_binDir()}/server.dart').readAsStringSync();
      expect(source, contains('cardMatcherClassifier('));
      expect(source, contains('CARD_MATCHER_URL'));
    });
  });

  group('AC6 failures give a clear 503', () {
    test('service down gives 503', () async {
      final (status, body) = await _identifyWith(FakeMatcher(
          (_) async => throw http.ClientException('Connection refused')));
      expect(status, 503);
      expect(_code(body), 'CARD_MATCHER_UNAVAILABLE');
      expect((body['error'] as Map)['message'], isNotEmpty);
    });

    test('service down on a real closed port gives 503', () async {
      // Bind then close a port so nothing is listening on it.
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final classify = cardMatcherClassifier(Uri.parse('http://127.0.0.1:$port'),
          timeout: const Duration(seconds: 5));
      final response =
          await handleIdentify(await _upload(), _secret, classify: classify);
      expect(response.statusCode, 503);
    });

    test('service timeout gives 503 instead of hanging', () async {
      final watch = Stopwatch()..start();
      final (status, body) = await _identifyWith(
        FakeMatcher((_) => Completer<http.Response>().future),
        timeout: const Duration(milliseconds: 100),
      );
      expect(status, 503);
      expect(_code(body), 'CARD_MATCHER_UNAVAILABLE');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('service 5xx gives 503', () async {
      final (status, body) = await _identifyWith(FakeMatcher((_) async =>
          http.Response('{"error":{"code":"MATCHER_ERROR"}}', 500)));
      expect(status, 503);
      expect(_code(body), 'CARD_MATCHER_UNAVAILABLE');
    });

    test('service 4xx (image it cannot read) gives 503 with no internals', () async {
      final (status, body) = await _identifyWith(FakeMatcher((_) async =>
          http.Response('{"error":{"code":"INVALID_IMAGE","message":"x"}}', 400)));
      expect(status, 503);
      expect(jsonEncode(body), isNot(contains('matcher.test')));
    });

    test('service returns invalid JSON gives 503', () async {
      for (final reply in ['not json', '[]', '{"cardId": 5}', '{}']) {
        final (status, body) = await _identifyWith(
            FakeMatcher((_) async => http.Response(reply, 200)));
        expect(status, 503, reason: reply);
        expect(_code(body), 'CARD_MATCHER_UNAVAILABLE');
      }
    });

    // Guests may scan with no token (Story #48), but a bad token never
    // reaches the service.
    test('an invalid token is rejected before the service is called', () async {
      final matcher =
          FakeMatcher((_) async => http.Response(jsonEncode(_knownBody), 200));
      final (status, _) =
          await _identifyWith(matcher, request: await _upload(token: 'not-a-jwt'));
      expect(status, 401);
      expect(matcher.requests, isEmpty);
    });

    test('a non-image is rejected before the service is called', () async {
      final matcher =
          FakeMatcher((_) async => http.Response(jsonEncode(_knownBody), 200));
      final (status, _) = await _identifyWith(matcher,
          request: await _upload(
              bytes: Uint8List.fromList(utf8.encode('hello')), type: 'image/jpeg'));
      expect(status, 415);
      expect(matcher.requests, isEmpty);
    });
  });

  group('cardMatcherHealthCheck for GET /api/health (#54)', () {
    final base = Uri.parse('http://matcher.test:8765');

    DependencyCheck checkWith(MockClientHandler handler) =>
        cardMatcherHealthCheck(base, client: MockClient(handler));

    test('M1 up: calls GET /health and returns ok with the model version',
        () async {
      late http.Request sent;
      final result = await checkWith((request) async {
        sent = request;
        return http.Response(
            jsonEncode({'status': 'ok', 'modelVersion': 'card-matcher-v0.3.0'}),
            200);
      })();

      expect(sent.method, 'GET');
      expect(sent.url.toString(), 'http://matcher.test:8765/health');
      expect(result.state, CheckState.ok);
      expect(result.modelVersion, 'card-matcher-v0.3.0');
    });

    test('M2 an error status, bad JSON or a non-ok status throws', () async {
      for (final response in [
        http.Response('oops', 500),
        http.Response('not json', 200),
        http.Response(jsonEncode({'status': 'loading'}), 200),
      ]) {
        await expectLater(checkWith((_) async => response)(), throwsA(anything));
      }
    });

    test('M3 no connection throws', () async {
      await expectLater(
        checkWith((_) async => throw http.ClientException('refused'))(),
        throwsA(anything),
      );
    });
  });
}

/// auth_server/bin, whether the tests run from the repo root or auth_server.
String _binDir() =>
    Directory('bin').existsSync() && File('bin/server.dart').existsSync()
        ? 'bin'
        : 'auth_server/bin';
