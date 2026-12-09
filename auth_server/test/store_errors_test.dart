// Story #12: database failures never reach the client as raw errors.
import 'dart:convert';

import 'package:flutter_application_1/screens/auth/user_store.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/store_errors.dart';

Future<(int, String, List<String>)> _send(Object error) async {
  final logged = <String>[];
  final handler = const Pipeline()
      .addMiddleware(handleStoreErrors(log: logged.add))
      .addHandler((_) => throw error);
  final response =
      await handler(Request('GET', Uri.parse('http://localhost/x')));
  return (response.statusCode, await response.readAsString(), logged);
}

void main() {
  test('a database failure becomes a generic 503', () async {
    final (status, body, logged) = await _send(const UserStoreUnavailable(
        'MySQL error 1045 (app_api@db.internal:3306/app_db)'));

    expect(status, 503);
    expect(jsonDecode(body), {'error': 'Service unavailable'});
    for (final secret in ['1045', 'app_api', 'db.internal', '3306', 'MySQL']) {
      expect(body, isNot(contains(secret)));
    }
    expect(logged.single, contains('MySQL error 1045'),
        reason: 'the details are logged on the server');
  });

  test('a duplicate email becomes the usual 409', () async {
    final (status, body, logged) = await _send(const DuplicateEmail());
    expect(status, 409);
    expect(jsonDecode(body), {'error': 'Could not register'});
    expect(logged, isEmpty);
  });

  test('other responses pass through unchanged', () async {
    final handler = const Pipeline()
        .addMiddleware(handleStoreErrors())
        .addHandler((_) => Response.ok('fine'));
    final response =
        await handler(Request('GET', Uri.parse('http://localhost/x')));
    expect(response.statusCode, 200);
    expect(await response.readAsString(), 'fine');
  });

  test('in-memory store matches the MySQL store rules', () async {
    final store = InMemoryUserStore();
    await store.save('Ash@Example.com', 'hash', 'Ash');
    await expectLater(store.save(' ash@example.com ', 'hash2', 'Other'),
        throwsA(isA<DuplicateEmail>()));
    expect(await store.updateName('ASH@example.com', 'Ash K.'), isTrue);
    expect(await store.getName('ash@example.com'), 'Ash K.');
    expect(await store.updateName('nobody@example.com', 'X'), isFalse);
    expect(await store.delete('ash@example.com'), isTrue);
    expect(await store.exists('ash@example.com'), isFalse);
    expect(await store.delete('ash@example.com'), isFalse);
  });
}
