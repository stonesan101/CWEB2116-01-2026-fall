// Story #56: a signed-in user's scan history.
//
// The fake-store groups always run. The "MySQL" group needs the same settings
// as scan_store_test.dart, and is skipped otherwise. Only ever use a throwaway
// database.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:flutter_application_1/screens/auth/user_store.dart';
import 'package:http/http.dart' as http;
import 'package:mysql_client/mysql_client.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/db_config.dart';
import '../bin/history.dart';
import '../bin/identify.dart';
import '../bin/mysql_user_store.dart';
import '../bin/scan_store.dart';
import '../bin/seed_cards.dart';
import '../bin/store_errors.dart';
import 'scan_store_test.dart' show testSeed;
import 'test_secret.dart';
import 'seed_lock.dart';

final _env = Platform.environment;
final _secret = SecretKey('test-secret');
final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
const _ash = 'ash@test.local';
const _photo = '0123456789abcdef0123456789abcdef.jpg';

final _scan = HistoryScan(
  id: 7,
  cardId: 'test-025',
  cardName: 'Pikachu',
  setName: 'Test Set',
  number: '025',
  confidence: 0.97,
  feedback: 'correct',
  createdAt: DateTime.utc(2026, 12, 1, 10, 30),
);

/// Holds Ash's scans, newest first. Other emails own nothing.
class FakeHistoryStore implements HistoryStore {
  List<HistoryScan> scans = [];
  HistoryCursor? before;

  @override
  Future<List<HistoryScan>> list(String email,
      {required int limit, HistoryCursor? before}) async {
    this.before = before;
    return email == _ash ? scans.take(limit).toList() : [];
  }

  @override
  Future<HistoryScan?> find(String email, int id) async =>
      email == _ash ? scans.where((s) => s.id == id).firstOrNull : null;

  @override
  Future<StoredImage?> image(String email, int id) async =>
      await find(email, id) == null
          ? null
          : (name: _photo, contentType: 'image/jpeg');

  @override
  Future<String?> delete(String email, int id) async {
    if (await find(email, id) == null) return null;
    scans = scans.where((s) => s.id != id).toList();
    return _photo;
  }
}

class DownHistoryStore extends FakeHistoryStore {
  @override
  Future<List<HistoryScan>> list(String email,
          {required int limit, HistoryCursor? before}) async =>
      throw const UserStoreUnavailable('MySQL error 2002 (app_api@db:3306)');
}

String _token(String email, {Duration expiresIn = const Duration(hours: 1)}) =>
    JWT({'email': email}).sign(_secret, expiresIn: expiresIn);

/// Sends a request to [handler] as [email], or with [authorization].
Future<Response> _send(Handler handler, String path,
    {String method = 'GET', String? email = _ash, String? authorization}) async {
  final auth =
      authorization ?? (email == null ? null : 'Bearer ${_token(email)}');
  return handler(Request(method, Uri.parse('http://localhost/$path'),
      headers: {'authorization': ?auth}));
}

Future<Map<String, dynamic>> _json(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

Future<List<int>> _bytes(Response response) =>
    response.read().expand((b) => b).toList();

void main() {
  late Directory dir;
  late UploadDir uploads;
  late FakeHistoryStore store;
  late Handler handler;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('poki-history-');
    uploads = UploadDir.open(dir.path);
    store = FakeHistoryStore()..scans = [_scan];
    handler = historyHandler(_secret, store, uploads);
  });
  tearDown(() => dir.delete(recursive: true));

  File photo() => File('${dir.path}/$_photo')..writeAsBytesSync(_jpeg);

  test('AC1 a scan has exactly the fields of the story', () async {
    final response = await _send(handler, '');
    expect(response.statusCode, 200);
    final scans = (await _json(response))['scans'] as List;
    expect(scans.single, {
      'id': 7,
      'cardId': 'test-025',
      'cardName': 'Pikachu',
      'set': 'Test Set',
      'number': '025',
      'confidence': 0.97,
      'feedback': 'correct',
      'correctedCard': null,
      'createdAt': '2026-12-01T10:30:00.000Z',
    });
  });

  group('AC2 paging', () {
    setUp(() {
      store.scans = [
        for (var id = 60; id > 0; id--)
          HistoryScan(id: id, createdAt: DateTime.utc(2026, 12, 1, 0, 0, id)),
      ];
    });

    Future<(List<int>, String?)> page(String query) async {
      final body = await _json(await _send(handler, query));
      return (
        [for (final s in body['scans'] as List) s['id'] as int],
        body['next'] as String?
      );
    }

    test('the limit is 20 unless given', () async {
      expect((await page('')).$1, hasLength(20));
      expect((await page('?limit=1')).$1, [60]);
      expect((await page('?limit=50')).$1, hasLength(50));
    });

    test('next continues after the last scan', () async {
      final (ids, next) = await page('?limit=3');
      expect(ids, [60, 59, 58]);
      await page('?limit=3&before=$next');
      expect(store.before!.id, 58);
      expect(store.before!.createdAt, DateTime.utc(2026, 12, 1, 0, 0, 58));
    });

    test('next is null on the last page', () async {
      store.scans = store.scans.take(3).toList();
      expect((await page('?limit=3')).$2, isNull);
      expect((await page('?limit=2')).$2, isNotNull);
    });

    for (final query in [
      'limit=0',
      'limit=51',
      'limit=-1',
      'limit=x',
      'limit=',
      'before=',
      'before=x',
      'before=1',
      "before=1_1' OR '1'='1",
      'before=99999999999_1',
      'before=1_99999999999999999999',
    ]) {
      test('"$query" is a 400', () async {
        expect((await _send(handler, '?$query')).statusCode, 400);
      });
    }
  });

  test('AC3 one scan has the same fields', () async {
    final response = await _send(handler, '7');
    expect(response.statusCode, 200);
    expect(await _json(response), _scan.toJson());
  });

  group('AC4 the image', () {
    test('is sent with its content type and is not cached by others', () async {
      photo();
      final response = await _send(handler, '7/image');
      expect(response.statusCode, 200);
      expect(response.headers['content-type'], 'image/jpeg');
      expect(response.headers['cache-control'], contains('private'));
      expect(await _bytes(response), _jpeg);
    });

    test('is a 404 when the file is gone', () async {
      expect((await _send(handler, '7/image')).statusCode, 404);
    });
  });

  group('AC5 delete', () {
    test('removes the scan and its image, with 204', () async {
      final file = photo();
      final response = await _send(handler, '7', method: 'DELETE');
      expect(response.statusCode, 204);
      expect(await response.readAsString(), isEmpty);
      expect(store.scans, isEmpty);
      expect(file.existsSync(), isFalse);
    });

    test('still works when the image is already gone', () async {
      expect((await _send(handler, '7', method: 'DELETE')).statusCode, 204);
    });
  });

  group('AC6 the same 404', () {
    for (final (method, path) in [
      ('GET', ''),
      ('GET', '/image'),
      ('DELETE', ''),
    ]) {
      test("$method <id>$path: someone else's, missing or malformed", () async {
        final file = photo();
        for (final (id, email) in [
          ('7', 'gary@test.local'), // Ash's scan
          ('8', _ash), // doesn't exist
          ('abc', _ash),
          ('-7', _ash),
          ('99999999999999999999', _ash),
          ('7%20OR%201=1', _ash),
        ]) {
          final response =
              await _send(handler, '$id$path', method: method, email: email);
          expect(response.statusCode, 404, reason: '$id as $email');
          expect(await response.readAsString(), '{"error":"Scan not found"}');
        }
        expect(store.scans, hasLength(1));
        expect(file.existsSync(), isTrue);
      });
    }
  });

  group('AC7 401', () {
    final otherKey = JWT({'email': _ash}).sign(SecretKey('other'));
    for (final (name, authorization) in [
      ('no token', null),
      ('not a bearer token', 'Basic abc'),
      ('an invalid token', 'Bearer not-a-jwt'),
      ('another key', 'Bearer $otherKey'),
      (
        'an expired token',
        'Bearer ${_token(_ash, expiresIn: const Duration(seconds: -1))}'
      ),
      ('a token without an email', 'Bearer ${JWT({'sub': 'x'}).sign(_secret)}'),
      ('a token that is only text', 'Bearer ${JWT('text').sign(_secret)}'),
    ]) {
      test(name, () async {
        photo();
        for (final (method, path) in [
          ('GET', ''),
          ('GET', '7'),
          ('GET', '7/image'),
          ('DELETE', '7'),
        ]) {
          final response = await _send(handler, path,
              method: method, email: null, authorization: authorization);
          expect(response.statusCode, 401, reason: '$method $path');
        }
        expect(store.scans, hasLength(1));
      });
    }
  });

  test('without a database a signed-in user gets 503, a guest 401', () async {
    handler = historyHandler(_secret, null, null);
    expect((await _send(handler, '')).statusCode, 503);
    expect((await _send(handler, '', email: null)).statusCode, 401);
  });

  test('a database failure is a 503 without details', () async {
    final log = <String>[];
    final response = await _send(
        handleStoreErrors(log: log.add)(
            historyHandler(_secret, DownHistoryStore(), uploads)),
        '');
    expect(response.statusCode, 503);
    expect(await response.readAsString(), isNot(contains('MySQL')));
    expect(log.single, contains('2002'));
  });

  test('SR1 a user id sent by the client is ignored', () async {
    final response = await _send(handler, '?user_id=1&email=$_ash',
        email: 'gary@test.local');
    expect((await _json(response))['scans'], isEmpty);
  });

  test('SR1 no query is run without preparedQuery', () {
    final source = File('auth_server/bin/history.dart').readAsStringSync();
    expect(source, isNot(contains('.execute(')));
    expect(source, contains('user_id = '));
  });

  test('SR2 no file name or user is ever in a JSON answer', () async {
    for (final path in ['', '7']) {
      final body = await (await _send(handler, path)).readAsString();
      expect(body, isNot(contains('.jpg')));
      expect(body, isNot(contains('user')));
    }
  });

  test('SR3 only names made by the server are read', () async {
    photo();
    File('${dir.path}/other.txt').writeAsStringSync('x');
    expect(await uploads.read(_photo), _jpeg);
    for (final name in ['other.txt', '../$_photo', '', '.', _photo.toUpperCase()]) {
      expect(await uploads.read(name), isNull, reason: name);
    }
  });

  _mysqlTests(() => uploads, () => dir);
}

void _mysqlTests(UploadDir Function() uploads, Directory Function() dir) {
  final ready = [
    'TEST_DB_HOST',
    'TEST_DB_SEED_USER',
    'TEST_DB_SEED_PASSWORD',
  ].every((key) => (_env[key] ?? '').isNotEmpty);

  group('MySQL', () {
    late DbConfig db;
    late MySqlUserStore users;
    late Handler handler;
    late Future<void> Function() unlock;
    final run = DateTime.now().microsecondsSinceEpoch;
    final ash = 'history-ash-$run@test.local';
    final gary = 'history-gary-$run@test.local';

    DbConfig config(String user, String password) => DbConfig(
          host: _env['TEST_DB_HOST']!,
          port: int.parse(_env['TEST_DB_PORT'] ?? '3306'),
          database: _env['TEST_DB_NAME'] ?? 'app_db',
          user: user,
          password: password,
        );

    Future<List<Map<String, String?>>> rows(String sql,
        [List<Object?> params = const []]) async {
      final conn = await MySQLConnection.createConnection(
        host: db.host,
        port: db.port,
        userName: db.user,
        password: db.password,
        databaseName: db.database,
      );
      await conn.connect();
      try {
        final statement = await conn.prepare(sql);
        final result = await statement.execute(params);
        await statement.deallocate();
        return [for (final row in result.rows) row.assoc()];
      } finally {
        await conn.close();
      }
    }

    Future<int> save(String email, {String? cardId = 'test-025'}) =>
        ScanSaver(uploads(), MySqlScanStore(db)).save(
          email: email,
          image: _jpeg,
          contentType: 'image/jpeg',
          result: Classification(
              label: 'x',
              confidence: 0.97,
              cardId: cardId,
              known: cardId != null),
        );

    Future<void> giveFeedback(int scanId, {required bool correct}) => rows(
        'INSERT INTO feedback (prediction_id, user_id, is_correct) '
        'SELECT p.id, s.user_id, ? FROM predictions p '
        'JOIN scans s ON s.id = p.scan_id WHERE s.id = ?',
        [correct ? 1 : 0, scanId]);

    Future<List<int>> ids(String email) async {
      final body = await _json(await _send(handler, '', email: email));
      return [for (final s in body['scans'] as List) s['id'] as int];
    }

    setUpAll(() async {
      db = config(_env['TEST_DB_USER'] ?? '', _env['TEST_DB_PASSWORD'] ?? '');
      users = MySqlUserStore(db);
      unlock = await lockSeedTables(db);
      await CardSeeder(config(_env['TEST_DB_SEED_USER']!,
              _env['TEST_DB_SEED_PASSWORD']!))
          .write(testSeed);
    });
    tearDownAll(() => unlock());
    setUp(() async {
      await users.save(ash, r'$2a$hash', 'Ash');
      await users.save(gary, r'$2a$hash', 'Gary');
      handler = historyHandler(_secret, MySqlHistoryStore(db), uploads());
    });
    tearDown(() async {
      await users.delete(ash);
      await users.delete(gary);
    });

    test("AC1 lists only the caller's scans with their card", () async {
      final id = await save(ash);
      await save(gary);

      final body =
          await _json(await _send(handler, '', email: ash.toUpperCase()));
      final scan = (body['scans'] as List).single as Map<String, dynamic>;
      expect(scan['id'], id);
      // Story #118: the TCGdex id, so the app can show the card's details.
      expect(scan['cardId'], 'test-025');
      expect(scan['cardName'], 'Pikachu');
      expect(scan['set'], 'Test Set');
      expect(scan['number'], '025');
      expect(scan['confidence'], 0.97);
      expect(scan['feedback'], 'none');
      final created = DateTime.parse(scan['createdAt'] as String);
      expect(created.isUtc, isTrue);
      expect(DateTime.now().difference(created).inMinutes.abs(), lessThan(5));
    });

    test('AC1 an unrecognised scan has no card', () async {
      final id = await save(ash, cardId: null);
      final scan = await _json(await _send(handler, '$id', email: ash));
      for (final field in [
        'cardId',
        'cardName',
        'set',
        'number',
        'confidence',
      ]) {
        expect(scan[field], isNull, reason: field);
      }
    });

    test("AC1 shows the caller's feedback", () async {
      for (final correct in [true, false]) {
        final id = await save(ash);
        await giveFeedback(id, correct: correct);
        final scan = await _json(await _send(handler, '$id', email: ash));
        expect(scan['feedback'], correct ? 'correct' : 'wrong');
      }
    });

    test('AC1 newest first by time, then by id', () async {
      final made = [for (var i = 0; i < 3; i++) await save(ash)];
      // A scan with an older time but a newer id.
      await rows(
          'INSERT INTO scans (user_id, image_path, image_mime_type, '
          'image_size_bytes, status, created_at) '
          "SELECT id, 'old.jpg', 'image/jpeg', 8, 'completed', "
          "'2020-01-01 00:00:00' FROM users WHERE email = ?",
          [ash]);
      final listed = await ids(ash);
      expect(listed.take(3), made.reversed);
      expect(listed.last, greaterThan(made.last));
    });

    test('AC2 pages cover every scan once, even after a delete', () async {
      final made = [for (var i = 0; i < 5; i++) await save(ash)];
      var body = await _json(await _send(handler, '?limit=2', email: ash));
      final seen = [for (final s in body['scans'] as List) s['id'] as int];
      // The scan the cursor points at is gone before the next page is read.
      await _send(handler, '${seen.last}', method: 'DELETE', email: ash);
      while (body['next'] != null) {
        body = await _json(await _send(
            handler, '?limit=2&before=${body['next']}',
            email: ash));
        seen.addAll([for (final s in body['scans'] as List) s['id'] as int]);
      }
      expect(seen, made.reversed);
    });

    test('AC4 and AC6 the image is only for its owner', () async {
      final id = await save(ash);
      final mine = await _send(handler, '$id/image', email: ash);
      expect(mine.statusCode, 200);
      expect(mine.headers['content-type'], 'image/jpeg');
      expect(await _bytes(mine), _jpeg);
      expect((await _send(handler, '$id/image', email: gary)).statusCode, 404);
    });

    test('AC5 deletes the rows and the image', () async {
      final id = await save(ash);
      await giveFeedback(id, correct: true);
      final prediction =
          (await rows('SELECT id FROM predictions WHERE scan_id = ?', [id]))
              .single['id'];
      final file = dir().listSync().single;

      final response =
          await _send(handler, '$id', method: 'DELETE', email: ash);

      expect(response.statusCode, 204);
      expect(await rows('SELECT id FROM scans WHERE id = ?', [id]), isEmpty);
      expect(
          await rows('SELECT id FROM predictions WHERE id = ?', [prediction]),
          isEmpty);
      expect(
          await rows('SELECT id FROM feedback WHERE prediction_id = ?',
              [prediction]),
          isEmpty);
      expect(file.existsSync(), isFalse);
    });

    test("AC6 a deleted or someone else's scan is a 404 everywhere", () async {
      final garys = await save(gary);
      final gone = await save(ash);
      await _send(handler, '$gone', method: 'DELETE', email: ash);
      for (final id in [garys, gone]) {
        for (final (method, path) in [
          ('GET', ''),
          ('GET', '/image'),
          ('DELETE', ''),
        ]) {
          final response =
              await _send(handler, '$id$path', method: method, email: ash);
          expect(response.statusCode, 404, reason: '$method $id$path');
          expect(await response.readAsString(), '{"error":"Scan not found"}');
        }
      }
      expect(await ids(gary), [garys]);
      expect(dir().listSync(), hasLength(1));
    });

    test('a token for a deleted account sees nothing', () async {
      expect(await ids('nobody-$run@test.local'), isEmpty);
    });

    test('an unreachable database is a 503', () async {
      final down = handleStoreErrors(log: (_) {})(historyHandler(
          _secret,
          MySqlHistoryStore(
            DbConfig(
              host: '127.0.0.1',
              port: 1, // nothing listens here
              database: 'app_db',
              user: 'app_api',
              password: 'secret-that-must-not-leak',
            ),
            timeout: const Duration(seconds: 2),
          ),
          uploads()));
      expect((await _send(down, '', email: ash)).statusCode, 503);
    });

    test('the real server serves the history of a logged-in user', () async {
      final server = await Process.start('dart', ['run', 'bin/server.dart'],
          environment: {
            'PORT': '8098',
            'JWT_SECRET': testJwtSecret,
            'DB_HOST': db.host,
            'DB_PORT': '${db.port}',
            'DB_NAME': db.database,
            'DB_USER': db.user,
            'DB_PASSWORD': db.password,
            'UPLOAD_DIR': dir().path,
          },
          workingDirectory: 'auth_server');
      addTearDown(server.kill);
      await server.stdout.first;

      Uri url(String path) => Uri.parse('http://localhost:8098$path');
      final email = 'history-e2e-$run@test.local';
      addTearDown(() => users.delete(email));
      Future<http.Response> post(String path) => http.post(url(path),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(
              {'name': 'E2E', 'email': email, 'password': 'Test1234!'}));
      await post('/register');
      final token = jsonDecode((await post('/login')).body)['token'];
      final auth = {'Authorization': 'Bearer $token'};
      final id = await save(email);
      final scan = url('/api/history/$id');

      expect((await http.get(url('/api/history'))).statusCode, 401);
      final list = await http.get(url('/api/history'), headers: auth);
      expect(jsonDecode(list.body)['scans'][0]['id'], id);
      final one = await http.get(scan, headers: auth);
      expect(jsonDecode(one.body)['cardName'], 'Pikachu');
      final image =
          await http.get(url('/api/history/$id/image'), headers: auth);
      expect(image.bodyBytes, _jpeg);
      expect((await http.delete(scan, headers: auth)).statusCode, 204);
      expect((await http.get(scan, headers: auth)).statusCode, 404);
    }, timeout: const Timeout(Duration(seconds: 60)));
  },
      timeout: const Timeout(Duration(seconds: 60)),
      skip: ready
          ? null
          : 'Set TEST_DB_HOST, TEST_DB_SEED_USER, TEST_DB_SEED_PASSWORD and '
              'the other TEST_DB_ settings to run');
}
