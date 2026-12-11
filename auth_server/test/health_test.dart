import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/health.dart';

/// Fake dependency checks, so no real database or network is needed.
Future<DependencyResult> up() async => const DependencyResult(CheckState.ok);
Future<DependencyResult> down() async =>
    const DependencyResult(CheckState.down);

/// Crashes instead of answering.
Future<DependencyResult> crashes() async => throw Exception('boom');

/// Never answers, like a dependency that hangs.
Future<DependencyResult> hangs() => Completer<DependencyResult>().future;

/// A card matcher that is up and reports its model.
Future<DependencyResult> matcherUp() async =>
    const DependencyResult(CheckState.ok, modelVersion: 'card-matcher-v0.3.0');

/// Crashes with a message that looks like a real database error, full of
/// details that must never reach the response.
Future<DependencyResult> leaky() async => throw Exception(
  'connect failed: host db.internal:3306 user app_api password hunter2',
);

/// Calls GET /api/health on [service] and returns the status code and JSON.
Future<(int, Map<String, dynamic>)> getHealth(HealthService service) async {
  final response = await service.handle(
    Request('GET', Uri.parse('http://localhost/api/health')),
  );
  final body =
      jsonDecode(await response.readAsString()) as Map<String, dynamic>;
  return (response.statusCode, body);
}

void main() {
  group('GET /api/health', () {
    test('H1 needs no token and returns status, version and checks', () async {
      final (code, body) = await getHealth(HealthService());

      expect(code, 200);
      expect(body.keys, containsAll(['status', 'version', 'checks']));
      expect(body['checks'], isA<Map>());
    });

    test('H2 returns 200 "ok" when every check is up', () async {
      final service = HealthService(database: up, cardMatcher: up);
      final (code, body) = await getHealth(service);

      expect(code, 200);
      expect(body['status'], 'ok');
      expect(body['checks']['database'], 'ok');
      expect(body['checks']['cardMatcher'], 'ok');
    });

    test('H3 returns 503 "degraded" when the card matcher is down', () async {
      final service = HealthService(database: up, cardMatcher: down);
      final (code, body) = await getHealth(service);

      expect(code, 503);
      expect(body['status'], 'degraded');
      expect(body['checks']['cardMatcher'], 'down');
      expect(body['checks']['database'], 'ok'); // still reported
    });

    test('H4 returns 503 "degraded" when the database is down', () async {
      final service = HealthService(database: down, cardMatcher: up);
      final (code, body) = await getHealth(service);

      expect(code, 503);
      expect(body['status'], 'degraded');
      expect(body['checks']['database'], 'down');
      expect(body['checks']['cardMatcher'], 'ok'); // still reported
    });

    test('H5 returns 503 "degraded" when both checks are down', () async {
      final service = HealthService(database: down, cardMatcher: down);
      final (code, body) = await getHealth(service);

      expect(code, 503);
      expect(body['status'], 'degraded');
      expect(body['checks']['database'], 'down');
      expect(body['checks']['cardMatcher'], 'down');
    });

    test('H6 returns 200 "ok" when a check is not configured', () async {
      final service = HealthService(database: up, cardMatcher: null);
      final (code, body) = await getHealth(service);

      expect(code, 200);
      expect(body['status'], 'ok');
      expect(body['checks']['database'], 'ok');
      expect(body['checks']['cardMatcher'], 'not_configured');
    });

    test('H7 a check that throws counts as "down"', () async {
      final service = HealthService(database: crashes, cardMatcher: up);
      final (code, body) = await getHealth(service);

      expect(code, 503);
      expect(body['status'], 'degraded');
      expect(body['checks']['database'], 'down');
      expect(body['checks']['cardMatcher'], 'ok'); // still reported
    });

    test(
      'H8 nothing configured returns 200 "ok" with not_configured checks',
      () async {
        final (code, body) = await getHealth(HealthService());

        expect(code, 200);
        expect(body['status'], 'ok');
        expect(body['checks']['database'], 'not_configured');
        expect(body['checks']['cardMatcher'], 'not_configured');
        expect(body['checks']['modelVersion'], isNull);
      },
    );

    test('H9 a check that hangs counts as "down"', () async {
      final service = HealthService(
        database: hangs,
        cardMatcher: up,
        checkTimeout: const Duration(milliseconds: 50),
      );
      final (code, body) = await getHealth(service);

      expect(code, 503);
      expect(body['status'], 'degraded');
      expect(body['checks']['database'], 'down');
      expect(body['checks']['cardMatcher'], 'ok'); // still reported
    });

    test('H10 both checks hang and the request still finishes in about one '
        'timeout', () async {
      final service = HealthService(
        database: hangs,
        cardMatcher: hangs,
        checkTimeout: const Duration(milliseconds: 200),
      );
      final stopwatch = Stopwatch()..start();
      final (code, body) = await getHealth(service);
      stopwatch.stop();

      expect(code, 503);
      expect(body['status'], 'degraded');
      expect(body['checks']['database'], 'down');
      expect(body['checks']['cardMatcher'], 'down');
      // One after another would take at least 400 ms; together, about 200 ms.
      expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 400)));
    });

    test(
      'H11 a failing check leaks no hostnames, ports, users or error text',
      () async {
        final response = await HealthService(
          database: leaky,
          cardMatcher: up,
        ).handle(Request('GET', Uri.parse('http://localhost/api/health')));
        final text = await response.readAsString();

        expect(response.statusCode, 503);
        for (final secret in [
          'db.internal',
          '3306',
          'app_api',
          'hunter2',
          'connect failed',
        ]) {
          expect(text, isNot(contains(secret)));
        }
        // The check itself is still reported, just as "down".
        expect(jsonDecode(text)['checks']['database'], 'down');
      },
    );

    test(
      'H12 modelVersion comes from the card matcher when it is up',
      () async {
        final service = HealthService(database: up, cardMatcher: matcherUp);
        final (code, body) = await getHealth(service);

        expect(code, 200);
        expect(body['status'], 'ok');
        expect(body['checks']['database'], 'ok');
        expect(body['checks']['cardMatcher'], 'ok');
        expect(body['checks']['modelVersion'], 'card-matcher-v0.3.0');
      },
    );

    test(
      'H13 modelVersion is still reported when only the database is down',
      () async {
        final service = HealthService(database: leaky, cardMatcher: matcherUp);
        final (code, body) = await getHealth(service);

        expect(code, 503);
        expect(body['status'], 'degraded');
        expect(body['checks']['database'], 'down');
        expect(body['checks']['cardMatcher'], 'ok');
        expect(body['checks']['modelVersion'], 'card-matcher-v0.3.0');
      },
    );

    test(
      'H14 modelVersion is reported when the database is not configured',
      () async {
        final service = HealthService(database: null, cardMatcher: matcherUp);
        final (code, body) = await getHealth(service);

        expect(code, 200);
        expect(body['status'], 'ok');
        expect(body['checks']['database'], 'not_configured');
        expect(body['checks']['cardMatcher'], 'ok');
        expect(body['checks']['modelVersion'], 'card-matcher-v0.3.0');
      },
    );

    test('H15 modelVersion is null when the card matcher is down', () async {
      final service = HealthService(database: null, cardMatcher: leaky);
      final (code, body) = await getHealth(service);

      expect(code, 503);
      expect(body['status'], 'degraded');
      expect(body['checks']['database'], 'not_configured');
      expect(body['checks']['cardMatcher'], 'down');
      expect(body['checks']['modelVersion'], isNull);
    });

    group('caching', () {
      late int calls;
      late DateTime now;
      late HealthService service;

      setUp(() {
        calls = 0;
        now = DateTime(2026, 1, 1, 12);
        Future<DependencyResult> countingUp() async {
          calls++;
          return const DependencyResult(CheckState.ok);
        }

        service = HealthService(database: countingUp, now: () => now);
      });

      test('H16 two requests within 10 seconds run the checks once', () async {
        await getHealth(service);
        now = now.add(const Duration(seconds: 5));
        final (code, _) = await getHealth(service);

        expect(code, 200);
        expect(calls, 1);
      });

      test('H17 after 10 seconds the checks run again', () async {
        await getHealth(service);
        now = now.add(const Duration(seconds: 11));
        await getHealth(service);

        expect(calls, 2);
      });
    });

    group('server log', () {
      late List<String> logged;
      late DateTime now;
      late DependencyCheck matcher;
      late HealthService service;

      setUp(() {
        logged = [];
        now = DateTime(2026, 1, 1, 12);
        matcher = up;
        service = HealthService(
          database: up,
          cardMatcher: () => matcher(),
          now: () => now,
          log: logged.add,
        );
      });

      /// Asks again after the cache has expired, so the checks really run.
      Future<void> askLater() async {
        now = now.add(const Duration(seconds: 11));
        await getHealth(service);
      }

      test('H18 says scanning is unavailable when the card matcher goes down',
          () async {
        matcher = down;
        await getHealth(service);

        expect(logged, hasLength(1));
        expect(logged.single, contains('degraded'));
        expect(logged.single, contains('card scanning unavailable'));
      });

      test('H19 says accounts are unavailable when the database goes down',
          () async {
        final dbDown = HealthService(database: down, log: logged.add);
        await getHealth(dbDown);

        expect(logged.single, contains('accounts and saved scans unavailable'));
      });

      test('H20 logs only when the status changes, then logs the recovery',
          () async {
        await getHealth(service); // ok: nothing to report
        matcher = down;
        await askLater(); // ok -> degraded
        await askLater(); // still degraded: no new line
        matcher = up;
        await askLater(); // degraded -> ok

        expect(logged, hasLength(2));
        expect(logged.first, contains('card scanning unavailable'));
        expect(logged.last, contains('recovered'));
      });

      test('H21 the log line leaks no error details either', () async {
        final leakyDb = HealthService(database: leaky, log: logged.add);
        await getHealth(leakyDb);

        for (final secret in ['db.internal', '3306', 'app_api', 'hunter2']) {
          expect(logged.single, isNot(contains(secret)));
        }
      });
    });
  });
}
