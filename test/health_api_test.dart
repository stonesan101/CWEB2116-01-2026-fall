import 'dart:async';

import 'package:flutter_application_1/services/health_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final baseUrl = Uri.parse('http://localhost:8080');

  /// A HealthApi whose "server" is [handler] instead of the real network.
  HealthApi apiWith(
    MockClientHandler handler, {
    Duration timeout = const Duration(seconds: 5),
  }) =>
      HealthApi(baseUrl: baseUrl, client: MockClient(handler), timeout: timeout);

  group('HealthApi', () {
    test('healthy server returns healthy and calls GET /api/health', () async {
      late http.Request sent;
      final api = apiWith((request) async {
        sent = request;
        return http.Response('{"status":"ok"}', 200);
      });

      expect(await api.check(), HealthStatus.healthy);
      expect(sent.method, 'GET');
      expect(sent.url.toString(), 'http://localhost:8080/api/health');
    });

    test('503 "degraded" (a dependency is down) counts as not healthy',
        () async {
      // Decision for #54: the app keeps showing "Offline mode" when the server
      // is up but the database or card matcher isn't. The server logs which
      // feature is unavailable instead.
      final api = apiWith(
        (_) async => http.Response(
          '{"status":"degraded","version":"1.0.0","checks":'
          '{"database":"ok","cardMatcher":"down","modelVersion":null}}',
          503,
        ),
      );
      expect(await api.check(), HealthStatus.invalidResponse);
    });

    test('server error returns invalidResponse', () async {
      final api = apiWith((_) async => http.Response('oops', 500));
      expect(await api.check(), HealthStatus.invalidResponse);
    });

    test('body that is not JSON returns invalidResponse', () async {
      final api = apiWith((_) async => http.Response('not json', 200));
      expect(await api.check(), HealthStatus.invalidResponse);
    });

    test('JSON without "status": "ok" returns invalidResponse', () async {
      final api = apiWith((_) async => http.Response('{}', 200));
      expect(await api.check(), HealthStatus.invalidResponse);
    });

    test('no connection returns unreachable', () async {
      final api = apiWith((_) async => throw http.ClientException('offline'));
      expect(await api.check(), HealthStatus.unreachable);
    });

    test('no reply in time returns timeout', () async {
      final api = apiWith(
        (_) => Completer<http.Response>().future, // never answers
        timeout: const Duration(milliseconds: 50),
      );
      expect(await api.check(), HealthStatus.timeout);
    });
  });
}