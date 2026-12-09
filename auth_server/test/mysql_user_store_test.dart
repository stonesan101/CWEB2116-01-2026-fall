// Story #12: accounts in the MySQL `users` table, reached as app_api.
//
// Runs only against a throwaway test database. Set TEST_DB_HOST, TEST_DB_PORT,
// TEST_DB_NAME, TEST_DB_USER and TEST_DB_PASSWORD (the app_api account) after
// running database/setup on it; otherwise these tests are skipped. Never point
// them at a database with real data.
import 'dart:io';

import 'package:flutter_application_1/screens/auth/user_store.dart';
import 'package:test/test.dart';

import '../bin/db_config.dart';
import '../bin/mysql_user_store.dart';

final _env = Platform.environment;

DbConfig? _testConfig() {
  if ((_env['TEST_DB_HOST'] ?? '').isEmpty) return null;
  return DbConfig.fromEnv({
    'DB_HOST': _env['TEST_DB_HOST']!,
    'DB_PORT': _env['TEST_DB_PORT'] ?? '3306',
    'DB_NAME': _env['TEST_DB_NAME'] ?? 'app_db',
    'DB_USER': _env['TEST_DB_USER'] ?? '',
    'DB_PASSWORD': _env['TEST_DB_PASSWORD'] ?? '',
  });
}

void main() {
  final config = _testConfig();
  final skip = config == null
      ? 'Set TEST_DB_HOST and the other TEST_DB_ settings to run'
      : null;

  // Unique per run, so reruns never collide; every test removes its rows.
  final run = DateTime.now().microsecondsSinceEpoch;
  String email(String name) => 'it-$name-$run@test.local';

  late MySqlUserStore store;
  setUp(() {
    if (config != null) store = MySqlUserStore(config);
  });

  test('save inserts a row that exists, get and login read', () async {
    final e = email('save');
    addTearDown(() => store.delete(e));

    expect(await store.exists(e), isFalse);
    await store.save(e, r'$2a$10$hashhashhash', 'Ash');

    expect(await store.exists(e), isTrue);
    expect(await store.getPasswordHash(e), r'$2a$10$hashhashhash');
    expect(await store.getName(e), 'Ash');
    expect(await store.isAdmin(e), isFalse);
  }, skip: skip);

  test('emails are matched without case or spaces', () async {
    final e = email('case');
    addTearDown(() => store.delete(e));
    await store.save('  ${e.toUpperCase()} ', 'hash', 'Misty');

    expect(await store.exists(e), isTrue);
    expect(await store.getName(e.toUpperCase()), 'Misty');
  }, skip: skip);

  test('a second account with the same email is a DuplicateEmail', () async {
    final e = email('dup');
    addTearDown(() => store.delete(e));
    await store.save(e, 'hash', 'Brock');

    await expectLater(
        store.save(e.toUpperCase(), 'hash2', 'Other'), throwsA(isA<DuplicateEmail>()));
    expect(await store.getName(e), 'Brock', reason: 'the first account is kept');
  }, skip: skip);

  test('updateName changes the display name', () async {
    final e = email('update');
    addTearDown(() => store.delete(e));
    await store.save(e, 'hash', 'Gary');

    expect(await store.updateName(e, 'Gary Oak'), isTrue);
    expect(await store.getName(e), 'Gary Oak');
    expect(await store.updateName(e, 'Gary Oak'), isTrue,
        reason: 'the same name still counts as found');
    expect(await store.updateName(email('nobody'), 'X'), isFalse);
  }, skip: skip);

  test('delete removes the account', () async {
    final e = email('delete');
    await store.save(e, 'hash', 'Tracey');

    expect(await store.delete(e), isTrue);
    expect(await store.exists(e), isFalse);
    expect(await store.delete(e), isFalse);
  }, skip: skip);

  test('SQL in an email or name is stored as plain text', () async {
    final e = email("x' OR 1=1 --");
    final other = email('other');
    addTearDown(() async {
      await store.delete(e);
      await store.delete(other);
    });
    await store.save(other, 'hash', 'Other');
    await store.save(e, 'hash', "Robert'); DROP TABLE users; --");

    expect(await store.getName(e), "Robert'); DROP TABLE users; --");
    expect(await store.getName("' OR 1=1 --"), isNull,
        reason: 'the quote does not match every row');
    expect(await store.exists(other), isTrue, reason: 'users table still there');
    expect(await store.delete("' OR '1'='1"), isFalse, reason: 'deletes nothing');
    expect(await store.exists(other), isTrue);
  }, skip: skip);

  test('an admin is read from the role column', () async {
    final admin = _env['TEST_DB_ADMIN_EMAIL'];
    expect(admin, isNotNull, reason: 'seed an admin user and set TEST_DB_ADMIN_EMAIL');
    expect(await store.isAdmin(admin!), isTrue);
  }, skip: skip ?? ((_env['TEST_DB_ADMIN_EMAIL'] ?? '').isEmpty
      ? 'Set TEST_DB_ADMIN_EMAIL to a seeded admin to run'
      : null));

  test('a stopped or unreachable database is UserStoreUnavailable', () async {
    final down = MySqlUserStore(
      DbConfig(
        host: '127.0.0.1',
        port: 1, // nothing listens here
        database: 'app_db',
        user: 'app_api',
        password: 'secret-that-must-not-leak',
      ),
      timeout: const Duration(seconds: 2),
    );

    for (final call in <Future<Object?> Function()>[
      () => down.exists('a@b.c'),
      () => down.save('a@b.c', 'h', 'n'),
      () => down.delete('a@b.c'),
    ]) {
      await expectLater(
          call(),
          throwsA(isA<UserStoreUnavailable>().having(
              (e) => e.reason, 'reason', isNot(contains('secret-that-must-not-leak')))));
    }
  });

  test('a wrong password is UserStoreUnavailable, not a crash', () async {
    final wrong = MySqlUserStore(DbConfig(
      host: config!.host,
      port: config.port,
      database: config.database,
      user: config.user,
      password: 'definitely-wrong',
    ));
    await expectLater(wrong.ping(), throwsA(isA<UserStoreUnavailable>()));
  }, skip: skip);
}
