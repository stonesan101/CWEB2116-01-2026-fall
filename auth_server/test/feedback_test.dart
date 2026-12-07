// Story #58: "Was this correct?" feedback on a saved scan.
// Test names start with the acceptance (AC) or security (SR) criterion.
//
// The fake-store tests always run. The "MySQL" group needs the same settings
// as scan_store_test.dart, and is skipped otherwise. Only ever use a throwaway
// database.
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
import '../bin/feedback.dart';
import '../bin/history.dart';
import '../bin/identify.dart';
import '../bin/mysql_user_store.dart';
import '../bin/scan_store.dart';
import '../bin/seed_cards.dart';
import 'scan_store_test.dart' show testSeed;
import 'seed_lock.dart';

final _env = Platform.environment;
final _secret = SecretKey('test-secret');
final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
const _ash = 'ash@test.local';

/// Ash owns scan 7. Cards are the test seed's.
class FakeFeedbackStore implements FeedbackStore {
  final saved = <int, ({bool isCorrect, String? correctedCardId})>{};

  @override
  Future<FeedbackSaved?> save(String email, int scanId,
      {required bool isCorrect, String? correctedCardId}) async {
    if (email != _ash || scanId != 7) return null;
    if (correctedCardId != null &&
        !['test-025', 'test-133'].contains(correctedCardId)) {
      throw const UnknownCard();
    }
    final existed = saved.containsKey(scanId);
    saved[scanId] = (isCorrect: isCorrect, correctedCardId: correctedCardId);
    return existed ? FeedbackSaved.updated : FeedbackSaved.created;
  }
}

String _token(String email, {Duration expiresIn = const Duration(hours: 1)}) =>
    JWT({'email': email}).sign(_secret, expiresIn: expiresIn);

Future<Response> _post(Handler handler, Object? body,
        {String? email = _ash, String? authorization}) =>
    Future.sync(() => handler(Request(
          'POST',
          Uri.parse('http://localhost/api/feedback'),
          headers: {
            'content-type': 'application/json',
            'authorization':
                ?authorization ?? (email == null ? null : 'Bearer ${_token(email)}'),
          },
          body: body is String ? body : jsonEncode(body),
        )));

Future<Map<String, dynamic>> _json(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

Future<Request> _upload({String? email}) async {
  final url = Uri.parse('http://localhost/api/identify');
  final multipart = http.MultipartRequest('POST', url)
    ..files.add(http.MultipartFile.fromBytes('image', _jpeg,
        filename: 'capture.jpg', contentType: MediaType.parse('image/jpeg')));
  final body = await multipart.finalize().toBytes();
  return Request('POST', url,
      headers: {
        ...multipart.headers,
        'authorization': ?email == null ? null : 'Bearer ${_token(email)}',
      },
      body: body);
}

Future<Map<String, dynamic>> _identify(double confidence,
    {Future<double?> Function()? threshold}) async {
  final response = await handleIdentify(await _upload(), _secret,
      classify: (_, _) async => Classification(
          label: 'Pikachu',
          confidence: confidence,
          cardId: 'test-025',
          known: true),
      confidenceThreshold: threshold);
  return ((await _json(response))['data'] as Map)['result']
      as Map<String, dynamic>;
}

void main() {
  late FakeFeedbackStore store;
  late Handler handler;

  setUp(() {
    store = FakeFeedbackStore();
    handler = feedbackHandler(_secret, store);
  });

  group('AC1 saving feedback', () {
    test('a correct answer is a 201 with the saved answer', () async {
      final response = await _post(handler, {'scanId': 7, 'isCorrect': true});
      expect(response.statusCode, 201);
      expect(await _json(response),
          {'scanId': 7, 'feedback': 'correct', 'correctedCardId': null});
      expect(store.saved[7], (isCorrect: true, correctedCardId: null));
    });

    test('a wrong answer with a correction is a 201', () async {
      final response = await _post(handler,
          {'scanId': 7, 'isCorrect': false, 'correctedCardId': 'test-133'});
      expect(response.statusCode, 201);
      expect((await _json(response))['feedback'], 'wrong');
      expect(store.saved[7], (isCorrect: false, correctedCardId: 'test-133'));
    });

    test('a wrong answer without a correction ("Not sure") is a 201', () async {
      final response = await _post(handler, {'scanId': 7, 'isCorrect': false});
      expect(response.statusCode, 201);
      expect(store.saved[7], (isCorrect: false, correctedCardId: null));
    });
  });

  group('AC2 400', () {
    for (final (name, body) in [
      ('a correction on a correct answer',
          {'scanId': 7, 'isCorrect': true, 'correctedCardId': 'test-133'}),
      ('a card that is not in objects',
          {'scanId': 7, 'isCorrect': false, 'correctedCardId': 'nope-001'}),
      ('an empty card id', {'scanId': 7, 'isCorrect': false, 'correctedCardId': ''}),
      ('a card id that is not text',
          {'scanId': 7, 'isCorrect': false, 'correctedCardId': 133}),
      ('a missing isCorrect', {'scanId': 7}),
      ('isCorrect as text', {'scanId': 7, 'isCorrect': 'true'}),
      ('a missing scanId', {'isCorrect': true}),
      ('scanId as text', {'scanId': '7', 'isCorrect': true}),
      ('a scanId below 1', {'scanId': 0, 'isCorrect': true}),
      ('a list', [7, true]),
      ('not JSON', 'scanId=7'),
      ('an empty body', ''),
    ]) {
      test(name, () async {
        final response = await _post(handler, body);
        expect(response.statusCode, 400, reason: name);
        expect((await _json(response))['error'], isA<String>());
        expect(store.saved, isEmpty);
      });
    }
  });

  test('AC3 sending again updates the answer with 200', () async {
    await _post(handler, {'scanId': 7, 'isCorrect': true});
    final response = await _post(handler,
        {'scanId': 7, 'isCorrect': false, 'correctedCardId': 'test-025'});
    expect(response.statusCode, 200);
    expect(store.saved, hasLength(1));
    expect(store.saved[7], (isCorrect: false, correctedCardId: 'test-025'));
  });

  group('AC4', () {
    test("someone else's or a missing scan is a 404", () async {
      for (final (id, email) in [(7, 'gary@test.local'), (8, _ash)]) {
        final response =
            await _post(handler, {'scanId': id, 'isCorrect': true}, email: email);
        expect(response.statusCode, 404, reason: '$id as $email');
        expect(await _json(response), {'error': 'Scan not found'});
      }
      expect(store.saved, isEmpty);
    });

    final otherKey = JWT({'email': _ash}).sign(SecretKey('other'));
    for (final (name, authorization) in [
      ('no token', null),
      ('not a bearer token', 'Basic abc'),
      ('an invalid token', 'Bearer not-a-jwt'),
      ('another key', 'Bearer $otherKey'),
      ('an expired token',
          'Bearer ${_token(_ash, expiresIn: const Duration(seconds: -1))}'),
    ]) {
      test('$name is a 401', () async {
        final response = await _post(handler, {'scanId': 7, 'isCorrect': true},
            email: null, authorization: authorization);
        expect(response.statusCode, 401);
        expect(store.saved, isEmpty);
      });
    }

    test('without a database a signed-in user gets 503', () async {
      final response = await _post(
          feedbackHandler(_secret, null), {'scanId': 7, 'isCorrect': true});
      expect(response.statusCode, 503);
    });
  });

  group('AC5 lowConfidence', () {
    test('is true below the active threshold and false at or above it',
        () async {
      Future<double?> threshold() async => 0.9;
      expect((await _identify(0.89, threshold: threshold))['lowConfidence'],
          isTrue);
      expect((await _identify(0.9, threshold: threshold))['lowConfidence'],
          isFalse);
      expect((await _identify(0.97, threshold: threshold))['lowConfidence'],
          isFalse);
    });

    test('uses 0.7, the schema default, without a database or active model',
        () async {
      for (final threshold in [null, () async => null]) {
        expect((await _identify(0.69, threshold: threshold))['lowConfidence'],
            isTrue);
        expect((await _identify(0.7, threshold: threshold))['lowConfidence'],
            isFalse);
      }
    });

    test('a failing threshold lookup still identifies the card', () async {
      final result =
          await _identify(0.5, threshold: () async => throw StateError('down'));
      expect(result['label'], 'Pikachu');
      expect(result['lowConfidence'], isTrue);
    });
  });

  test('AC6 a scan in history has its feedback and corrected card', () {
    HistoryScan scan({String? feedback, String? id, String? name}) => HistoryScan(
          id: 1,
          createdAt: DateTime.utc(2026, 12, 7),
          feedback: feedback,
          correctedCardId: id,
          correctedCardName: name,
        );
    expect(scan().toJson()['feedback'], 'none');
    expect(scan().toJson()['correctedCard'], isNull);
    expect(scan(feedback: 'correct').toJson()['feedback'], 'correct');
    final wrong = scan(feedback: 'wrong', id: 'test-133', name: 'Eevee').toJson();
    expect(wrong['feedback'], 'wrong');
    expect(wrong['correctedCard'], {'id': 'test-133', 'name': 'Eevee'});
  });

  test('SR1 the user comes from the token, never the body', () async {
    final response = await _post(
        handler, {'scanId': 7, 'isCorrect': true, 'email': _ash, 'userId': 1},
        email: 'gary@test.local');
    expect(response.statusCode, 404);
    expect(store.saved, isEmpty);
  });

  test('SR2 no query is run without preparedQuery', () {
    final source = File('auth_server/bin/feedback.dart').readAsStringSync();
    expect(source, isNot(contains('.execute(')));
    expect(source, contains('preparedQuery('));
  });

  test('SR3 reviewStatus in the body is ignored', () async {
    final response = await _post(handler,
        {'scanId': 7, 'isCorrect': true, 'reviewStatus': 'approved'});
    expect(response.statusCode, 201);
    expect(await response.readAsString(), isNot(contains('approved')));
  });

  test('SR4 feedback is rate limited per user', () async {
    handler = feedbackHandler(_secret, store,
        limiter: GuestRateLimiter(maxRequests: 2));
    for (var i = 0; i < 2; i++) {
      expect((await _post(handler, {'scanId': 7, 'isCorrect': true})).statusCode,
          lessThan(300));
    }
    expect((await _post(handler, {'scanId': 7, 'isCorrect': true})).statusCode,
        429);
    // Another user has their own limit.
    expect(
        (await _post(handler, {'scanId': 7, 'isCorrect': true},
                email: 'gary@test.local'))
            .statusCode,
        404);
  });

  _mysqlTests();
}

void _mysqlTests() {
  final ready = [
    'TEST_DB_HOST',
    'TEST_DB_SEED_USER',
    'TEST_DB_SEED_PASSWORD',
  ].every((key) => (_env[key] ?? '').isNotEmpty);

  group('MySQL', () {
    late DbConfig db;
    late MySqlUserStore users;
    late Directory dir;
    late Handler handler;
    late Handler history;
    late Future<void> Function() unlock;
    final run = DateTime.now().microsecondsSinceEpoch;
    final ash = 'feedback-ash-$run@test.local';
    final gary = 'feedback-gary-$run@test.local';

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
        ScanSaver(UploadDir.open(dir.path), MySqlScanStore(db)).save(
          email: email,
          image: _jpeg,
          contentType: 'image/jpeg',
          result: Classification(
              label: 'x',
              confidence: 0.97,
              cardId: cardId,
              known: cardId != null),
        );

    Future<List<Map<String, String?>>> feedbackOf(int scanId) => rows(
        'SELECT f.is_correct, f.review_status, o.label AS corrected '
        'FROM feedback f JOIN predictions p ON p.id = f.prediction_id '
        'LEFT JOIN objects o ON o.id = f.corrected_object_id '
        'WHERE p.scan_id = ?',
        [scanId]);

    Future<Map<String, dynamic>> scanInHistory(int id, String email) async =>
        _json(await history(Request('GET',
            Uri.parse('http://localhost/api/history/$id'),
            headers: {'authorization': 'Bearer ${_token(email)}'})));

    setUpAll(() async {
      db = config(_env['TEST_DB_USER'] ?? '', _env['TEST_DB_PASSWORD'] ?? '');
      users = MySqlUserStore(db);
      unlock = await lockSeedTables(db);
      await CardSeeder(config(
              _env['TEST_DB_SEED_USER']!, _env['TEST_DB_SEED_PASSWORD']!))
          .write(testSeed);
    });
    tearDownAll(() => unlock());
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('poki-feedback-');
      await users.save(ash, r'$2a$hash', 'Ash');
      await users.save(gary, r'$2a$hash', 'Gary');
      handler = feedbackHandler(_secret, MySqlFeedbackStore(db));
      history =
          historyHandler(_secret, MySqlHistoryStore(db), UploadDir.open(dir.path));
    });
    tearDown(() async {
      await users.delete(ash);
      await users.delete(gary);
      await dir.delete(recursive: true);
    });

    test('AC1 saves a pending feedback row with 201', () async {
      final id = await save(ash);
      final response =
          await _post(handler, {'scanId': id, 'isCorrect': true}, email: ash);
      expect(response.statusCode, 201);
      expect(await feedbackOf(id), [
        {'is_correct': '1', 'review_status': 'pending', 'corrected': null},
      ]);
    });

    test('AC2 a correction on a correct answer or an unknown card is a 400',
        () async {
      final id = await save(ash);
      for (final body in [
        {'scanId': id, 'isCorrect': true, 'correctedCardId': 'test-133'},
        {'scanId': id, 'isCorrect': false, 'correctedCardId': 'nope-001'},
        {'scanId': id, 'isCorrect': false, 'correctedCardId': "' OR 1=1 --"},
      ]) {
        expect((await _post(handler, body, email: ash)).statusCode, 400,
            reason: '$body');
      }
      expect(await feedbackOf(id), isEmpty);
    });

    test('AC3 a second answer updates the same row with 200', () async {
      final id = await save(ash);
      await _post(handler, {'scanId': id, 'isCorrect': true}, email: ash);
      final response = await _post(handler,
          {'scanId': id, 'isCorrect': false, 'correctedCardId': 'test-133'},
          email: ash);
      expect(response.statusCode, 200);
      expect(await feedbackOf(id), [
        {'is_correct': '0', 'review_status': 'pending', 'corrected': 'test-133'},
      ]);
      // The same answer again is still an update.
      expect(
          (await _post(handler,
                  {'scanId': id, 'isCorrect': false, 'correctedCardId': 'test-133'},
                  email: ash))
              .statusCode,
          200);
    });

    test("AC4 another user's, a missing or an unrecognised scan is a 404",
        () async {
      final garys = await save(gary);
      final unrecognised = await save(ash, cardId: null);
      for (final id in [garys, unrecognised, garys + 100000]) {
        expect(
            (await _post(handler, {'scanId': id, 'isCorrect': true}, email: ash))
                .statusCode,
            404,
            reason: '$id');
      }
      expect(await feedbackOf(garys), isEmpty);
    });

    test("AC5 uses the active model's threshold", () async {
      final threshold = await activeConfidenceThreshold(db)();
      expect(threshold, closeTo(0.854, 0.0001)); // the test seed's
    });

    test('AC6 history shows none, correct and wrong with the card', () async {
      final id = await save(ash);
      expect((await scanInHistory(id, ash))['feedback'], 'none');
      await _post(handler, {'scanId': id, 'isCorrect': true}, email: ash);
      expect((await scanInHistory(id, ash))['feedback'], 'correct');
      await _post(handler,
          {'scanId': id, 'isCorrect': false, 'correctedCardId': 'test-133'},
          email: ash);
      final scan = await scanInHistory(id, ash);
      expect(scan['feedback'], 'wrong');
      expect(scan['correctedCard'], {'id': 'test-133', 'name': 'Eevee'});
    });

    test('SR3 the API user cannot change review_status', () async {
      final id = await save(ash);
      await _post(handler, {'scanId': id, 'isCorrect': true}, email: ash);
      expect(
          () => rows("UPDATE feedback SET review_status = 'approved'"),
          throwsA(anything));
    });
  },
      timeout: const Timeout(Duration(seconds: 60)),
      skip: ready
          ? null
          : 'Set TEST_DB_HOST, TEST_DB_SEED_USER, TEST_DB_SEED_PASSWORD and '
              'the other TEST_DB_ settings to run');
}
