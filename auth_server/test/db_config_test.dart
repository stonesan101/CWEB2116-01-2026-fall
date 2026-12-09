// Story #12: database settings come from the environment or a .env file.
import 'dart:io';

import 'package:test/test.dart';

import '../bin/db_config.dart';

const _full = {
  'DB_HOST': '127.0.0.1',
  'DB_PORT': '3307',
  'DB_NAME': 'app_db',
  'DB_USER': 'app_api',
  'DB_PASSWORD': 'not-a-real-password',
};

void main() {
  test('reads every setting', () {
    final config = DbConfig.fromEnv(_full)!;
    expect(config.host, '127.0.0.1');
    expect(config.port, 3307);
    expect(config.database, 'app_db');
    expect(config.user, 'app_api');
    expect(config.password, 'not-a-real-password');
    expect(config.secure, isTrue);
  });

  test('no DB_HOST means no database (in-memory users)', () {
    expect(DbConfig.fromEnv({}), isNull);
    expect(DbConfig.fromEnv({..._full, 'DB_HOST': '  '}), isNull);
  });

  test('defaults to port 3306 and database app_db', () {
    final config = DbConfig.fromEnv(
        {'DB_HOST': 'db', 'DB_USER': 'app_api', 'DB_PASSWORD': 'x'})!;
    expect(config.port, 3306);
    expect(config.database, 'app_db');
  });

  test('rejects a missing user or password and a bad port', () {
    expect(() => DbConfig.fromEnv({..._full}..remove('DB_USER')),
        throwsFormatException);
    expect(() => DbConfig.fromEnv({..._full, 'DB_PASSWORD': ''}),
        throwsFormatException);
    for (final port in ['abc', '0', '70000']) {
      expect(() => DbConfig.fromEnv({..._full, 'DB_PORT': port}),
          throwsFormatException);
    }
    expect(() => DbConfig.fromEnv({..._full, 'DB_SECURE': 'maybe'}),
        throwsFormatException);
  });

  test('never shows the password in logs or errors', () {
    final config = DbConfig.fromEnv(_full)!;
    expect(config.toString(), 'app_api@127.0.0.1:3307/app_db');
    expect(config.toString(), isNot(contains('not-a-real-password')));
    try {
      DbConfig.fromEnv({..._full, 'DB_PORT': 'bad'});
    } on FormatException catch (e) {
      expect(e.toString(), isNot(contains('not-a-real-password')));
    }
  });

  test('parses a .env file', () {
    final values = parseDotEnv('''
# The API connects as app_api
DB_HOST=127.0.0.1
DB_USER = app_api
DB_PASSWORD="quoted # not a comment"
DB_NAME='app_db'

not a setting
''');
    expect(values, {
      'DB_HOST': '127.0.0.1',
      'DB_USER': 'app_api',
      'DB_PASSWORD': 'quoted # not a comment',
      'DB_NAME': 'app_db',
    });
  });

  test('environment variables win over the .env file', () {
    final dir = Directory.systemTemp.createTempSync('db_config_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/.env')
      ..writeAsStringSync('DB_HOST=from-file\nDB_USER=file-user\n');

    final env = loadEnv({'DB_HOST': ''}, file);
    expect(env['DB_HOST'], '', reason: 'an empty variable turns MySQL off');
    expect(env['DB_USER'], 'file-user');
    expect(loadEnv({'A': '1'}, File('${dir.path}/missing.env')), {'A': '1'});
  });
}
