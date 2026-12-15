// Story #12: register, login, update and delete through the real server.
//
// The "in memory" group always runs. The "MySQL" group runs the same checks
// against a throwaway test database when TEST_DB_HOST and the other TEST_DB_
// settings are set (see mysql_user_store_test.dart), and is skipped otherwise.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../bin/db_config.dart';
import '../bin/mysql_user_store.dart';
import 'test_secret.dart';

final _env = Platform.environment;
const _password = 'Test1234!';

/// The server needs one when DB_HOST is set (Story #55); nothing is saved here.
final _uploads = Directory.systemTemp.createTempSync('poki-acct-');

/// Starts bin/server.dart on [port] and waits until it is listening.
Future<Process> _startServer(int port, Map<String, String> env) async {
  final p = await Process.start('dart', ['run', 'bin/server.dart'],
      environment: 
      {
        'PORT': '$port',
        'JWT_SECRET': testJwtSecret,
        'UPLOAD_DIR': _uploads.path,
        ...env,
      },
      workingDirectory: 'auth_server');
  await p.stdout.first;
  return p;
}

/// Relays TCP to MySQL so a test can stop and restart "the database" without
/// touching the real one.
class _DbRelay {
  _DbRelay(this._target);

  final DbConfig _target;
  final _open = <Socket>{};
  ServerSocket? _listener;
  int port = 0;

  Future<void> start() async {
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    _listener = listener;
    port = listener.port;
    listener.listen((client) async {
      _open.add(client);
      try {
        final db = await Socket.connect(_target.host, _target.port);
        _open.add(db);
        unawaited(client.cast<List<int>>().pipe(db).catchError((_) => null));
        unawaited(db.cast<List<int>>().pipe(client).catchError((_) => null));
      } on SocketException {
        client.destroy();
      }
    });
  }

  Future<void> stop() async {
    await _listener?.close();
    _listener = null;
    for (final socket in _open) {
      socket.destroy();
    }
    _open.clear();
  }
}

void _accountTests(String name, int port, Map<String, String> Function() env,
    {String? skip, DbConfig? db}) {
  group(name, () {
    final host = 'http://localhost:$port';
    late Process server;
    final run = DateTime.now().microsecondsSinceEpoch;
    var n = 0;
    final created = <String>[];

    setUpAll(() async => server = await _startServer(port, env()));
    tearDownAll(() async {
      server.kill();
      // Leave the test database as it was.
      if (db != null) {
        final store = MySqlUserStore(db);
        for (final email in created) {
          await store.delete(email);
        }
      }
    });

    Future<http.Response> send(String method, String path,
        {Object? body, String? token}) {
      final request = http.Request(method, Uri.parse('$host$path'))
        ..headers['Content-Type'] = 'application/json';
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
      if (body != null) request.body = jsonEncode(body);
      return request.send().then(http.Response.fromStream);
    }

    /// Registers a fresh account and returns its email and token.
    Future<(String, String)> signUp([String display = 'QA Test']) async {
      final email = 'acct-$run-${n++}@test.local';
      created.add(email);
      final reg = await send('POST', '/register',
          body: {'name': display, 'email': email, 'password': _password});
      expect(reg.statusCode, 200);
      final login = await send('POST', '/login',
          body: {'email': email, 'password': _password});
      expect(login.statusCode, 200);
      return (email, jsonDecode(login.body)['token'] as String);
    }

    test('register stores the account and login reads it', () async {
      final (email, _) = await signUp('Ash');
      final login = await send('POST', '/login',
          body: {'email': email.toUpperCase(), 'password': _password});
      expect(login.statusCode, 200);
      expect(jsonDecode(login.body)['name'], 'Ash');

      if (db != null) {
        final store = MySqlUserStore(db);
        expect(await store.exists(email), isTrue, reason: 'row is in users');
        expect(await store.getPasswordHash(email), startsWith(r'$2'),
            reason: 'only a bcrypt hash is stored');
        await store.delete(email);
      }
    });

    test('registering the same email again is rejected', () async {
      final (email, _) = await signUp();
      final again = await send('POST', '/register',
          body: {'name': 'Other', 'email': email, 'password': 'Other123!'});
      expect(again.statusCode, 409);
      expect(jsonDecode(again.body), {'error': 'Could not register'});
    });

    test('too long a name or email is a 400, not a database error', () async {
      final longName = await send('POST', '/register', body: {
        'name': 'x' * 101,
        'email': 'long-$run@test.local',
        'password': _password,
      });
      expect(longName.statusCode, 400);
      final longEmail = await send('POST', '/register', body: {
        'name': 'X',
        'email': '${'x' * 250}@test.local',
        'password': _password,
      });
      expect(longEmail.statusCode, 400);
    });

    test('register trims the name before checking and saving it', () async {
      final padded = '  ${'x' * 100}  ';
      final (email, _) = await signUp(padded);
      final login = await send('POST', '/login',
          body: {'email': email, 'password': _password});
      expect(jsonDecode(login.body)['name'], 'x' * 100);

      final blankEmail = 'blank-$run@test.local';
      created.add(blankEmail); // removed again if it was wrongly accepted
      final blank = await send('POST', '/register',
          body: {'name': '   ', 'email': blankEmail, 'password': _password});
      expect(blank.statusCode, 400);
    });

    test('a web client may use every account method (CORS)', () async {
      final preflight = await send('OPTIONS', '/api/account');
      expect(preflight.statusCode, 200);
      final allowed = preflight.headers['access-control-allow-methods']!
          .split(',')
          .map((m) => m.trim());
      expect(allowed, containsAll(['GET', 'POST', 'PATCH', 'DELETE']));
    });

    test('PATCH /api/account updates the display name', () async {
      final (email, token) = await signUp('Gary');
      final update = await send('PATCH', '/api/account',
          body: {'name': '  Gary Oak  '}, token: token);
      expect(update.statusCode, 200);
      expect(jsonDecode(update.body)['name'], 'Gary Oak');

      final login = await send('POST', '/login',
          body: {'email': email, 'password': _password});
      expect(jsonDecode(login.body)['name'], 'Gary Oak');
    });

    test('PATCH /api/account checks the token and the name', () async {
      final (_, token) = await signUp();
      expect((await send('PATCH', '/api/account', body: {'name': 'X'})).statusCode,
          401);
      expect(
          (await send('PATCH', '/api/account',
                  body: {'name': 'X'}, token: 'not-a-jwt'))
              .statusCode,
          401);
      for (final bad in ['', '   ', 'x' * 101, 42]) {
        final response = await send('PATCH', '/api/account',
            body: {'name': bad}, token: token);
        expect(response.statusCode, 400, reason: 'name $bad');
      }
    });

    test('DELETE /api/account needs the password, then deletes', () async {
      final (email, token) = await signUp();

      final noPassword =
          await send('DELETE', '/api/account', body: {}, token: token);
      expect(noPassword.statusCode, 400);
      final wrong = await send('DELETE', '/api/account',
          body: {'password': 'Wrong123!'}, token: token);
      expect(wrong.statusCode, 401);
      final noToken =
          await send('DELETE', '/api/account', body: {'password': _password});
      expect(noToken.statusCode, 401);

      final deleted = await send('DELETE', '/api/account',
          body: {'password': _password}, token: token);
      expect(deleted.statusCode, 204);

      final login = await send('POST', '/login',
          body: {'email': email, 'password': _password});
      expect(login.statusCode, 401, reason: 'the account is gone');
      final update = await send('PATCH', '/api/account',
          body: {'name': 'Ghost'}, token: token);
      expect(update.statusCode, 404, reason: 'an old token finds no account');
    });
  }, skip: skip);
}

void main() {
  tearDownAll(() => _uploads.deleteSync(recursive: true));

  _accountTests('in memory', 8091, () => {'DB_HOST': ''});

  final testDb = (_env['TEST_DB_HOST'] ?? '').isEmpty
      ? null
      : DbConfig.fromEnv({
          'DB_HOST': _env['TEST_DB_HOST']!,
          'DB_PORT': _env['TEST_DB_PORT'] ?? '3306',
          'DB_NAME': _env['TEST_DB_NAME'] ?? 'app_db',
          'DB_USER': _env['TEST_DB_USER'] ?? '',
          'DB_PASSWORD': _env['TEST_DB_PASSWORD'] ?? '',
        });
  _accountTests(
    'MySQL',
    8092,
    () => {
      'DB_HOST': testDb!.host,
      'DB_PORT': '${testDb.port}',
      'DB_NAME': testDb.database,
      'DB_USER': testDb.user,
      'DB_PASSWORD': testDb.password,
    },
    db: testDb,
    skip: testDb == null
        ? 'Set TEST_DB_HOST and the other TEST_DB_ settings to run'
        : null,
  );

  test('MySQL stopping mid-run is a 503, and login works once it is back',
      () async {
    final relay = _DbRelay(testDb!);
    await relay.start();
    addTearDown(relay.stop);
    final server = await _startServer(8095, {
      'DB_HOST': '127.0.0.1',
      'DB_PORT': '${relay.port}',
      'DB_NAME': testDb.database,
      'DB_USER': testDb.user,
      'DB_PASSWORD': testDb.password,
    });
    addTearDown(server.kill);
    final email = 'stop-${DateTime.now().microsecondsSinceEpoch}@test.local';
    addTearDown(() => MySqlUserStore(testDb).delete(email));

    Future<http.Response> post(String path) =>
        http.post(Uri.parse('http://localhost:8095$path'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(
                {'name': 'Ash', 'email': email, 'password': _password}));

    expect((await post('/register')).statusCode, 200);
    expect((await post('/login')).statusCode, 200);

    await relay.stop();
    final down = await post('/login');
    expect(down.statusCode, 503);
    for (final secret in ['127.0.0.1', testDb.user, testDb.password]) {
      expect(down.body, isNot(contains(secret)));
    }

    await relay.start();
    expect((await post('/login')).statusCode, 200,
        reason: 'the same server process recovers');
  },
      skip: testDb == null
          ? 'Set TEST_DB_HOST and the other TEST_DB_ settings to run'
          : null,
      timeout: const Timeout(Duration(seconds: 60)));

  group('startup', () {
    test('an unreachable database stops the server with a clear message',
        () async {
      final p = await Process.start('dart', ['run', 'bin/server.dart'],
          environment: {
            'PORT': '8093',
            'JWT_SECRET': testJwtSecret,
            'DB_HOST': '127.0.0.1',
            'DB_PORT': '1', // nothing listens here
            'DB_USER': 'app_api',
            'DB_PASSWORD': 'secret-that-must-not-leak',
            'UPLOAD_DIR': _uploads.path,
          },
          workingDirectory: 'auth_server');
      final out = p.stdout.transform(utf8.decoder).join();
      final err = p.stderr.transform(utf8.decoder).join();

      expect(await p.exitCode, 1);
      final log = '${await out}${await err}';
      expect(log, contains('Could not connect to MySQL'));
      expect(log, contains('app_api@127.0.0.1:1/app_db'));
      expect(log, isNot(contains('secret-that-must-not-leak')));
      expect(log, isNot(contains('Server listening')));
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('a missing password stops the server before connecting', () async {
      final p = await Process.start('dart', ['run', 'bin/server.dart'],
          environment: 
          {
            'PORT': '8094',
            'JWT_SECRET': testJwtSecret,
            'DB_HOST': 'db',
            'DB_USER': 'app_api',
            'DB_PASSWORD': '',
          },
          workingDirectory: 'auth_server');
      final err = p.stderr.transform(utf8.decoder).join();
      expect(await p.exitCode, 1);
      expect(await err, contains('DB_PASSWORD is not set'));
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
