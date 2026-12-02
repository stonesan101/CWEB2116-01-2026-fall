// Story #55: seeding `objects` and `model_versions`.
//
// The model folder is a tiny fixture written to a temp folder, and TCGdex is a
// fake HTTP client, so nothing here uses the network. The "MySQL" group needs
// the TEST_DB_ settings plus TEST_DB_SEED_USER and TEST_DB_SEED_PASSWORD
// (app_admin), and is skipped otherwise.
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mysql_client/mysql_client.dart';
import 'package:test/test.dart';

import '../bin/db_config.dart';
import '../bin/seed_cards.dart';
import 'seed_lock.dart';

final _env = Platform.environment;

const _labels = {
  // One entry per training image, so ids repeat.
  'card_ids': ['test-025', 'test-025', 'test-133'],
  'names': {'test-025': 'Pikachu', 'test-133': 'Eevee'},
};
const _matcher = {
  'model_version': 'card-matcher-v0.0.0',
  'architecture': 'resnet18',
  'image_size': 64,
  'threshold': 0.854,
};
const _results = {
  'model_version': 'card-matcher-v0.0.0',
  'eval_source': 'real_photos',
  'card_count': 2,
  'val_top1': 1.0,
  'test_top1': 0.9667,
  'test_top5': 1.0,
  'stress_top1': 0.999,
  'stress_top5': 1.0,
  'stress_unknown_rate': 0.003,
  'stress_wrong_accepted_rate': 0.0,
  'fine_tune_history': [
    {'epoch': 1, 'loss': 1.0},
  ],
};

Map<String, Object?> _card(String number, String name,
        {bool image = true, String? displayName}) =>
    {
      'id': 'test-$number',
      'localId': number,
      'name': displayName ?? name,
      'rarity': 'Common',
      'set': {'id': 'test', 'name': 'Test Set'},
      if (image) 'image': 'https://img.test/test/$number',
    };

/// Answers `/cards/<id>` from [cards]; anything else is a 404.
class FakeTcgdex {
  FakeTcgdex(this.cards);

  final Map<String, Map<String, Object?>> cards;
  final paths = <String>[];
  int failures = 0;

  http.Client get client => MockClient((request) async {
        paths.add(request.url.path);
        if (failures > 0) {
          failures--;
          return http.Response('busy', 503);
        }
        final card = cards[request.url.pathSegments.last];
        return card == null
            ? http.Response('{"status":404}', 404)
            : http.Response.bytes(utf8.encode(jsonEncode(card)), 200);
      });
}

void main() {
  late Directory dir;
  late File results;

  void write(String name, Object value) =>
      File('${dir.path}/$name').writeAsStringSync(jsonEncode(value));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('poki-model-');
    write('labels.json', _labels);
    write('matcher.json', _matcher);
    write('training_results.json', _results);
    results = File('${dir.path}/training_results.json');
  });
  tearDown(() => dir.delete(recursive: true));

  FakeTcgdex tcgdex() => FakeTcgdex({
        'test-025': _card('025', 'Pikachu'),
        'test-133': _card('133', 'Eevee', image: false),
      });

  Future<CardSeed> load(FakeTcgdex api) => loadSeed(
        modelDir: dir,
        results: results,
        client: api.client,
        baseUrl: Uri.parse('https://api.test/v2/en'),
        backoff: Duration.zero,
      );

  group('AC1 cards', () {
    test('come from labels.json and TCGdex, one per card', () async {
      final api = tcgdex();
      final seed = await load(api);

      expect(seed.cards, hasLength(2));
      final pikachu = seed.cards.first;
      expect(pikachu.id, 'test-025');
      expect(pikachu.name, 'Pikachu');
      expect(pikachu.setName, 'Test Set');
      expect(pikachu.attributes, {
        'setId': 'test',
        'number': '025',
        'rarity': 'Common',
        'imageUrl': 'https://img.test/test/025/high.png',
      });
      expect(api.paths, ['/v2/en/cards/test-025', '/v2/en/cards/test-133'],
          reason: 'each card is asked for once');
    });

    test('without a TCGdex picture have no image URL', () async {
      final seed = await load(tcgdex());
      expect(seed.cards.last.attributes['imageUrl'], isNull);
    });

    test('a busy TCGdex is retried', () async {
      final api = tcgdex()..failures = 2;
      expect((await load(api)).cards, hasLength(2));
    });

    test('a card TCGdex does not have stops the seed', () async {
      await expectLater(
          load(FakeTcgdex({'test-025': _card('025', 'Pikachu')})),
          throwsA(isA<SeedError>()
              .having((e) => e.message, 'message', contains('test-133'))));
    });
  });

  group('AC3 the model version', () {
    test('comes from matcher.json and the training results', () async {
      final model = (await load(tcgdex())).model;
      expect(model.name, 'card-matcher');
      expect(model.version, 'v0.0.0');
      expect(model.threshold, 0.854);
      expect(model.accuracy, 0.9667, reason: 'the real-photo test accuracy');
      expect(model.metrics['stress_top1'], 0.999);
      expect(model.metrics['eval_source'], 'real_photos');
      expect(model.metrics, isNot(contains('fine_tune_history')));
    });

    test('results of another model are refused', () async {
      write('training_results.json',
          {..._results, 'model_version': 'card-matcher-v9.9.9'});
      await expectLater(load(tcgdex()), throwsA(isA<SeedError>()));
    });
  });

  for (final name in ['labels.json', 'matcher.json', 'training_results.json']) {
    test('a missing or broken $name is a clear error, with no network', () async {
      final api = tcgdex();
      final file = File('${dir.path}/$name')..writeAsStringSync('{not json');
      await expectLater(
          load(api),
          throwsA(isA<SeedError>()
              .having((e) => e.message, 'message', contains(name))));
      file.deleteSync();
      await expectLater(
          load(api),
          throwsA(isA<SeedError>()
              .having((e) => e.message, 'message', contains(name))));
      expect(api.paths, isEmpty);
    });
  }

  final ready = [
    'TEST_DB_HOST', 'TEST_DB_SEED_USER', 'TEST_DB_SEED_PASSWORD',
  ].every((key) => (_env[key] ?? '').isNotEmpty);

  group('MySQL', () {
    late CardSeeder seeder;
    late Future<void> Function() unlock;

    Future<List<Map<String, String?>>> rows(String sql) async {
      final conn = await MySQLConnection.createConnection(
        host: _env['TEST_DB_HOST']!,
        port: int.parse(_env['TEST_DB_PORT'] ?? '3306'),
        userName: _env['TEST_DB_SEED_USER']!,
        password: _env['TEST_DB_SEED_PASSWORD']!,
        databaseName: _env['TEST_DB_NAME'] ?? 'app_db',
      );
      await conn.connect();
      try {
        return [for (final r in (await conn.execute(sql)).rows) r.assoc()];
      } finally {
        await conn.close();
      }
    }

    setUpAll(() async {
      final db = DbConfig(
        host: _env['TEST_DB_HOST']!,
        port: int.parse(_env['TEST_DB_PORT'] ?? '3306'),
        database: _env['TEST_DB_NAME'] ?? 'app_db',
        user: _env['TEST_DB_SEED_USER']!,
        password: _env['TEST_DB_SEED_PASSWORD']!,
      );
      seeder = CardSeeder(db);
      unlock = await lockSeedTables(db);
    });
    tearDownAll(() => unlock());

    test('AC1 fills objects', () async {
      await seeder.write(await load(tcgdex()));
      final card =
          (await rows("SELECT * FROM objects WHERE label = 'test-025'")).single;
      expect(card['display_name'], 'Pikachu');
      expect(card['category'], 'Test Set');
      expect(jsonDecode(card['attributes']!), {
        'setId': 'test',
        'number': '025',
        'rarity': 'Common',
        'imageUrl': 'https://img.test/test/025/high.png',
      });
    });

    test('AC2 running it twice adds nothing and updates changed cards',
        () async {
      await seeder.write(await load(tcgdex()));
      final first = await rows('SELECT id, label FROM objects ORDER BY id');
      final models = await rows('SELECT id FROM model_versions ORDER BY id');

      final changed = tcgdex()
        ..cards['test-133'] = _card('133', 'Eevee', displayName: 'Eevee ♀ é');
      await seeder.write(await load(changed));

      expect(await rows('SELECT id, label FROM objects ORDER BY id'), first);
      expect(
          await rows('SELECT id FROM model_versions ORDER BY id'), models);
      expect(
          (await rows("SELECT display_name FROM objects WHERE label = 'test-133'"))
              .single['display_name'],
          'Eevee ♀ é');
    });

    test('AC3 adds the model version and makes it the only active one',
        () async {
      write('matcher.json',
          {..._matcher, 'model_version': 'card-matcher-v0.0.1', 'threshold': 0.5});
      write('training_results.json',
          {..._results, 'model_version': 'card-matcher-v0.0.1'});
      await seeder.write(await load(tcgdex()));
      write('matcher.json', _matcher);
      write('training_results.json', _results);
      await seeder.write(await load(tcgdex()));

      final active =
          (await rows('SELECT * FROM model_versions WHERE is_active')).single;
      expect(active['name'], 'card-matcher');
      expect(active['version'], 'v0.0.0');
      expect(active['confidence_threshold'], '0.8540');
      expect(active['accuracy'], '0.9667');
      expect(jsonDecode(active['metrics']!)['stress_top1'], 0.999);
    });

    test('a failure part way changes nothing', () async {
      await seeder.write(await load(tcgdex()));
      final before = await rows('SELECT * FROM objects ORDER BY id');
      final seed = await load(tcgdex()
        ..cards['test-025'] = _card('025', 'Pikachu', displayName: 'Changed')
        ..cards['test-133'] =
            _card('133', 'Eevee', displayName: 'x' * 101)); // too long
      await expectLater(seeder.write(seed), throwsA(isA<SeedError>()));
      expect(await rows('SELECT * FROM objects ORDER BY id'), before);
    });

    test('SR1 SQL in a card name is stored as plain text', () async {
      const name = "Robert'); DROP TABLE objects; --";
      await seeder.write(await load(
          tcgdex()..cards['test-133'] = _card('133', '', displayName: name)));
      expect(
          (await rows("SELECT display_name FROM objects WHERE label = 'test-133'"))
              .single['display_name'],
          name);
    });
  },
      timeout: const Timeout(Duration(seconds: 60)),
      skip: ready
          ? null
          : 'Set TEST_DB_HOST, TEST_DB_SEED_USER and TEST_DB_SEED_PASSWORD to run');
}
