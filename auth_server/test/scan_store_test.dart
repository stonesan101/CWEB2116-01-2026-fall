// Story #55: every signed-in scan is saved with its prediction.
//
// The fake-store groups always run. The "MySQL" group needs the TEST_DB_
// settings plus TEST_DB_SEED_USER and TEST_DB_SEED_PASSWORD (app_admin, which
// may add cards and model versions), and is skipped otherwise. Only ever use a
// throwaway database.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:mysql_client/mysql_client.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/db_config.dart';
import '../bin/identify.dart';
import '../bin/mysql_user_store.dart';
import '../bin/scan_store.dart';
import '../bin/seed_cards.dart';
import 'seed_lock.dart';
import 'test_secret.dart';

final _env = Platform.environment;
final _secret = SecretKey('test-secret');
final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);

const _pikachu = Classification(
  label: 'Pikachu',
  confidence: 0.97,
  modelVersion: 'card-matcher-v0.0.0',
  cardId: 'test-025',
  known: true,
);
const _unknown = Classification(
  label: 'unknown',
  confidence: 0.41,
  modelVersion: 'card-matcher-v0.0.0',
  cardId: 'test-025',
);

Future<Request> _upload({
  String? email = 'ash@test.local',
  String filename = 'capture.jpg',
  String query = '',
}) async {
  final url = Uri.parse('http://localhost/api/identify$query');
  final multipart = http.MultipartRequest('POST', url)
    ..files.add(http.MultipartFile.fromBytes('image', _jpeg,
        filename: filename, contentType: MediaType.parse('image/jpeg')));
  final body = await multipart.finalize().toBytes();
  return Request('POST', url,
      headers: {
        ...multipart.headers,
        'content-length': '${body.length}',
        if (email != null)
          'authorization': 'Bearer ${JWT({'email': email}).sign(_secret)}',
      },
      body: body);
}

Future<(int, Map<String, dynamic>)> _identify(
  ScanSaver? saver, {
  Request? request,
  Classification result = _pikachu,
  ImageClassifier? classify,
}) async {
  final response = await handleIdentify(
    request ?? await _upload(),
    _secret,
    classify: classify ?? (_, _) async => result,
    saveScan: saver?.save,
  );
  return (
    response.statusCode,
    jsonDecode(await response.readAsString()) as Map<String, dynamic>,
  );
}

/// Remembers what it was asked to save, or fails.
class FakeScanStore implements ScanStore {
  final saved = <NewScan>[];
  Object? error;

  @override
  Future<int> insert(NewScan scan) async {
    if (error != null) throw error!;
    saved.add(scan);
    return saved.length;
  }
}

List<File> _files(Directory dir) =>
    dir.listSync(recursive: true).whereType<File>().toList();

void main() {
  late Directory dir;
  late UploadDir uploads;
  late FakeScanStore store;
  late ScanSaver saver;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('poki-uploads-');
    uploads = UploadDir.open(dir.path);
    store = FakeScanStore();
    saver = ScanSaver(uploads, store);
  });
  tearDown(() => dir.delete(recursive: true));

  group('AC4 a signed-in scan', () {
    test('stores the image and the scan', () async {
      final (status, _) = await _identify(saver);

      expect(status, 200);
      final scan = store.saved.single;
      expect(scan.email, 'ash@test.local');
      expect(scan.contentType, 'image/jpeg');
      expect(scan.sizeBytes, _jpeg.length);
      expect(scan.cardId, 'test-025');
      expect(scan.confidence, 0.97);
      final file = _files(dir).single;
      expect(file.readAsBytesSync(), _jpeg);
      expect(file.path, endsWith(scan.imagePath));
    });
  });

  group('AC5 the response', () {
    test('keeps its shape and adds scanId', () async {
      final (_, body) = await _identify(saver);

      final data = body['data'] as Map<String, dynamic>;
      expect(data.keys.toSet(),
          {'id', 'contentType', 'sizeBytes', 'result', 'scanId'});
      expect(data['scanId'], 1);
      expect(data['id'], startsWith('identification-'));
      expect(data['result'], {..._pikachu.toJson(), 'lowConfidence': false});
    });

    test('scanId is null when scans are not being saved', () async {
      final (status, body) = await _identify(null);
      expect(status, 200);
      expect((body['data'] as Map).containsKey('scanId'), isTrue);
      expect(body['data']['scanId'], isNull);
    });
  });

  test('AC6 an unknown card is saved without a prediction', () async {
    final (status, body) = await _identify(saver, result: _unknown);

    expect(status, 200);
    expect(body['data']['scanId'], 1);
    expect(store.saved.single.cardId, isNull);
    expect(_files(dir), hasLength(1));
  });

  test('AC7 nothing is saved when the matcher fails', () async {
    final (status, _) = await _identify(saver,
        classify: (_, _) async => throw const ClassifierUnavailable('down'));

    expect(status, 503);
    expect(store.saved, isEmpty);
    expect(_files(dir), isEmpty);
  });

  test('AC8 a guest scan is not stored', () async {
    final (status, body) =
        await _identify(saver, request: await _upload(email: null));

    expect(status, 200, reason: 'guests still get their card (#48)');
    expect(body['data']['scanId'], isNull);
    expect(store.saved, isEmpty);
    expect(_files(dir), isEmpty);
  });

  group('AC9 the database is down', () {
    test('the card is still returned, with no scanId and no file', () async {
      store.error = const ScanNotSaved('MySQL error 2002 (app_api@db:3306)');

      final (status, body) = await _identify(saver);

      expect(status, 200);
      expect(body['data']['scanId'], isNull);
      expect(body['data']['result']['cardId'], 'test-025');
      expect(jsonEncode(body), isNot(contains('MySQL')));
      expect(jsonEncode(body), isNot(contains('app_api')));
      expect(_files(dir), isEmpty);
    });

    test('an unexpected error does not crash the request either', () async {
      store.error = StateError('bug');
      final (status, body) = await _identify(saver);
      expect(status, 200);
      expect(body['data']['scanId'], isNull);
      expect(_files(dir), isEmpty);
    });

    test('a full or missing upload folder does not fail the scan', () async {
      await dir.delete(recursive: true);
      final (status, body) = await _identify(saver);
      await dir.create();
      expect(status, 200);
      expect(body['data']['scanId'], isNull);
      expect(store.saved, isEmpty);
    });
  });

  group('SR2 the stored file name', () {
    test('never comes from the upload', () async {
      await _identify(saver,
          request: await _upload(filename: '../../evil.php'));
      await _identify(saver, request: await _upload(filename: 'capture.jpg'));

      final names = [for (final scan in store.saved) scan.imagePath];
      expect(names, everyElement(matches(RegExp(r'^[0-9a-f]{32}\.jpg$'))));
      expect(names.toSet(), hasLength(2));
      expect(_files(dir), hasLength(2));
      expect(dir.parent.listSync().map((e) => e.path),
          isNot(contains(endsWith('evil.php'))));
    });

    test('has the extension of the detected type', () async {
      expect(await uploads.write(_jpeg, 'image/jpeg'), endsWith('.jpg'));
      expect(await uploads.write(_jpeg, 'image/png'), endsWith('.png'));
      expect(await uploads.write(_jpeg, 'image/webp'), endsWith('.webp'));
    });
  });

  group('SR3 UPLOAD_DIR', () {
    test('is created when missing', () {
      final nested = Directory('${dir.path}/a/b');
      UploadDir.open(nested.path);
      expect(nested.existsSync(), isTrue);
      expect(_files(dir), isEmpty, reason: 'the write check leaves no file');
    });

    test('must be set', () {
      expect(() => UploadDir.open(null), throwsFormatException);
      expect(() => UploadDir.open('  '), throwsFormatException);
    });

    test('must be writable', () {
      final file = File('${dir.path}/not-a-folder')..writeAsStringSync('x');
      expect(() => UploadDir.open(file.path), throwsFormatException);
    });

    test('must be outside Git', () {
      Directory('${dir.path}/repo/.git').createSync(recursive: true);
      expect(() => UploadDir.open('${dir.path}/repo/uploads'),
          throwsFormatException);
      // A worktree or submodule has a .git file instead of a folder.
      Directory('${dir.path}/tree').createSync();
      File('${dir.path}/tree/.git').writeAsStringSync('gitdir: x');
      expect(() => UploadDir.open('${dir.path}/tree/uploads'),
          throwsFormatException);
      expect(Directory('${dir.path}/repo/uploads').existsSync(), isFalse);
    });

    for (final (name, makePath) in [
      ('unwritable', (Directory d) {
        final file = File('${d.path}/file')..writeAsStringSync('x');
        return file.path;
      }),
      ('inside Git', (Directory d) => Directory('auth_server/uploads').absolute.path),
      ('not set', (Directory d) => ''),
    ]) {
      test('the server refuses to start when it is $name', () async {
        final p = await Process.start('dart', ['run', 'bin/server.dart'],
            environment: {
              'PORT': '8096',
              'JWT_SECRET': testJwtSecret,
              'DB_HOST': '127.0.0.1',
              'DB_PORT': '1', // nothing listens here; checked after UPLOAD_DIR
              'DB_USER': 'app_api',
              'DB_PASSWORD': 'secret-that-must-not-leak',
              'UPLOAD_DIR': makePath(dir),
            },
            workingDirectory: 'auth_server');
        final out = p.stdout.transform(utf8.decoder).join();
        final err = p.stderr.transform(utf8.decoder).join();
        // A server that did start would run on; don't leave it behind.
        final code = await p.exitCode.timeout(const Duration(seconds: 40),
            onTimeout: () {
          p.kill();
          return -1;
        });
        final log = '${await out}${await err}';
        expect(code, 1);
        expect(log, contains('UPLOAD_DIR'));
        expect(log, isNot(contains('secret-that-must-not-leak')));
        expect(log, isNot(contains('Server listening')));
        expect(Directory('auth_server/uploads').existsSync(), isFalse);
      }, timeout: const Timeout(Duration(seconds: 60)));
    }
  });

  test('SR4 a user id sent by the client is ignored', () async {
    await _identify(saver,
        request: await _upload(query: '?user_id=999&email=gary@test.local'));
    expect(store.saved.single.email, 'ash@test.local');
  });

  test('SR1 every query in the new code is a prepared statement', () {
    for (final name in ['scan_store.dart', 'seed_cards.dart']) {
      final source = File('auth_server/bin/$name').readAsStringSync();
      expect(source, isNot(matches(RegExp(r'\.execute\(\s*[\x27"]'))),
          reason: '$name runs SQL text directly');
      expect(source, isNot(matches(RegExp(r'VALUES\s*\([^)]*\$'))),
          reason: '$name builds SQL from a value');
    }
  });

  _mysqlTests(() => uploads, () => dir);
}

void _mysqlTests(UploadDir Function() uploads, Directory Function() dir) {
  final ready = [
    'TEST_DB_HOST', 'TEST_DB_SEED_USER', 'TEST_DB_SEED_PASSWORD',
  ].every((key) => (_env[key] ?? '').isNotEmpty);

  group('MySQL', () {
    late DbConfig db;
    late MySqlUserStore users;
    late ScanSaver saver;
    late Future<void> Function() unlock;
    final run = DateTime.now().microsecondsSinceEpoch;
    final ash = 'scan-ash-$run@test.local';
    final gary = 'scan-gary-$run@test.local';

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

    Future<List<Map<String, String?>>> scansOf(String email) => rows(
        'SELECT s.*, u.email FROM scans s JOIN users u ON u.id = s.user_id '
        'WHERE u.email = ? ORDER BY s.id',
        [email]);

    setUpAll(() async {
      db = config(
          _env['TEST_DB_USER'] ?? '', _env['TEST_DB_PASSWORD'] ?? '');
      users = MySqlUserStore(db);
      await users.save(ash, r'$2a$hash', 'Ash');
      await users.save(gary, r'$2a$hash', 'Gary');
      unlock = await lockSeedTables(db);
      await CardSeeder(config(_env['TEST_DB_SEED_USER']!,
              _env['TEST_DB_SEED_PASSWORD']!))
          .write(testSeed);
    });
    tearDownAll(() async {
      // Their scans and predictions go with them (ON DELETE CASCADE).
      await users.delete(ash);
      await users.delete(gary);
      await unlock();
    });
    setUp(() => saver = ScanSaver(uploads(), MySqlScanStore(db)));

    test('AC4 saves a completed scan and its prediction', () async {
      final (status, body) =
          await _identify(saver, request: await _upload(email: ash));

      expect(status, 200);
      final scan = (await scansOf(ash)).single;
      expect(body['data']['scanId'], int.parse(scan['id']!));
      expect(scan['status'], 'completed');
      expect(scan['image_mime_type'], 'image/jpeg');
      expect(scan['image_size_bytes'], '${_jpeg.length}');
      expect(File('${dir().path}/${scan['image_path']}').readAsBytesSync(),
          _jpeg);

      final prediction = (await rows(
        'SELECT o.label, p.confidence, p.rank_position, mv.name, mv.version, '
        'mv.is_active FROM predictions p '
        'JOIN objects o ON o.id = p.object_id '
        'JOIN model_versions mv ON mv.id = p.model_version_id '
        'WHERE p.scan_id = ?',
        [scan['id']],
      ))
          .single;
      expect(prediction['label'], 'test-025');
      expect(prediction['confidence'], '0.9700');
      expect(prediction['rank_position'], '1');
      expect(prediction['version'], 'v0.0.0');
      expect(prediction['is_active'], '1');
    });

    test('AC6 an unknown card has a completed scan and no prediction', () async {
      final (_, body) = await _identify(saver,
          request: await _upload(email: ash), result: _unknown);

      final id = body['data']['scanId'] as int;
      final scan = (await scansOf(ash)).last;
      expect(scan['id'], '$id');
      expect(scan['status'], 'completed');
      expect(await rows('SELECT id FROM predictions WHERE scan_id = ?', [id]),
          isEmpty);
    });

    test('a confidence just over 1 from rounding is still saved', () async {
      final (_, body) = await _identify(saver,
          request: await _upload(email: ash),
          result: const Classification(
              label: 'Pikachu',
              confidence: 1.0000001,
              cardId: 'test-025',
              known: true));
      expect(body['data']['scanId'], isNotNull);
    });

    test('a card missing from objects leaves no scan and no file', () async {
      final before = (await scansOf(ash)).length;
      final (status, body) = await _identify(saver,
          request: await _upload(email: ash),
          result: const Classification(
              label: 'Mew', confidence: 0.9, cardId: 'not-seeded', known: true));

      expect(status, 200);
      expect(body['data']['scanId'], isNull);
      expect(await scansOf(ash), hasLength(before));
      expect(_files(dir()), isEmpty);
    });

    test('SR4 the scan belongs to the user in the token', () async {
      final before = (await scansOf(ash)).length;
      await _identify(saver,
          request: await _upload(email: gary.toUpperCase(), query: '?user_id=1'));
      expect(await scansOf(gary), hasLength(1));
      expect(await scansOf(ash), hasLength(before));
    });

    test('a token for a deleted account saves nothing', () async {
      final (status, body) = await _identify(saver,
          request: await _upload(email: 'nobody-$run@test.local'));
      expect(status, 200);
      expect(body['data']['scanId'], isNull);
      expect(_files(dir()), isEmpty);
    });

    test('SR1 SQL in the matched card id is only ever a value', () async {
      final before = (await scansOf(ash)).length;
      final (_, body) = await _identify(saver,
          request: await _upload(email: ash),
          result: const Classification(
              label: 'x',
              confidence: 0.9,
              cardId: "test-025' OR '1'='1",
              known: true));
      expect(body['data']['scanId'], isNull);
      expect(await scansOf(ash), hasLength(before));
    });

    test('AC9 an unreachable database still returns the card', () async {
      final down = ScanSaver(
        uploads(),
        MySqlScanStore(
          DbConfig(
            host: '127.0.0.1',
            port: 1, // nothing listens here
            database: 'app_db',
            user: 'app_api',
            password: 'secret-that-must-not-leak',
          ),
          timeout: const Duration(seconds: 2),
        ),
      );
      final (status, body) =
          await _identify(down, request: await _upload(email: ash));
      expect(status, 200);
      expect(body['data']['scanId'], isNull);
      expect(_files(dir()), isEmpty);
    });

    test('the real server saves a scan after register and login', () async {
      final matcher = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => matcher.close(force: true));
      matcher.listen((request) async {
        await request.drain<void>();
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'cardId': 'test-025',
            'name': 'Pikachu',
            'score': 0.91,
            'known': true,
            'modelVersion': 'card-matcher-v0.0.0',
          }));
        await request.response.close();
      });

      final server = await Process.start('dart', ['run', 'bin/server.dart'],
          environment: {
            'PORT': '8097',
            'JWT_SECRET': testJwtSecret,
            'DB_HOST': db.host,
            'DB_PORT': '${db.port}',
            'DB_NAME': db.database,
            'DB_USER': db.user,
            'DB_PASSWORD': db.password,
            'UPLOAD_DIR': dir().path,
            'CARD_MATCHER_URL': 'http://127.0.0.1:${matcher.port}',
          },
          workingDirectory: 'auth_server');
      addTearDown(server.kill);
      await server.stdout.first;

      final email = 'scan-e2e-$run@test.local';
      addTearDown(() => users.delete(email));
      Future<http.Response> post(String path) =>
          http.post(Uri.parse('http://localhost:8097$path'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(
                  {'name': 'E2E', 'email': email, 'password': 'Test1234!'}));
      expect((await post('/register')).statusCode, 200);
      final token = jsonDecode((await post('/login')).body)['token'] as String;

      final upload = http.MultipartRequest(
          'POST', Uri.parse('http://localhost:8097/api/identify'))
        ..headers['Authorization'] = 'Bearer $token'
        ..files.add(http.MultipartFile.fromBytes('image', _jpeg,
            filename: 'x.jpg', contentType: MediaType.parse('image/jpeg')));
      final response = await http.Response.fromStream(await upload.send());

      expect(response.statusCode, 200);
      final scan = (await scansOf(email)).single;
      expect(jsonDecode(response.body)['data']['scanId'],
          int.parse(scan['id']!));
      expect(_files(dir()), hasLength(1));
    }, timeout: const Timeout(Duration(seconds: 60)));
  },
      timeout: const Timeout(Duration(seconds: 60)),
      skip: ready
          ? null
          : 'Set TEST_DB_HOST, TEST_DB_SEED_USER, TEST_DB_SEED_PASSWORD and '
              'the other TEST_DB_ settings to run');
}

/// Two made-up cards and a made-up model version.
const testSeed = CardSeed(
  cards: [
    SeedCard(
      id: 'test-025',
      name: 'Pikachu',
      setId: 'test',
      setName: 'Test Set',
      number: '025',
      rarity: 'Common',
      imageUrl: 'https://img.test/025/high.png',
    ),
    SeedCard(
      id: 'test-133',
      name: 'Eevee',
      setId: 'test',
      setName: 'Test Set',
      number: '133',
      rarity: 'Rare',
      imageUrl: null,
    ),
  ],
  model: SeedModel(
    name: 'card-matcher',
    version: 'v0.0.0',
    threshold: 0.854,
    accuracy: 0.9667,
    metrics: {'test_top1': 0.9667},
  ),
);
