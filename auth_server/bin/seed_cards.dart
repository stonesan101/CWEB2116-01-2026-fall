// Fills `objects` and `model_versions` from a trained card matcher and TCGdex
// (Story #55). See "Saving scans" in docs/database.md.
//
//   dart run auth_server/bin/seed_cards.dart --model-dir <folder> \
//       --results <training_results.json>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'db_config.dart';
import 'mysql_connection.dart';

const _defaultCardApi = 'https://api.tcgdex.net/v2/en';

class SeedCard {
  const SeedCard({
    required this.id,
    required this.name,
    required this.setId,
    required this.setName,
    required this.number,
    required this.rarity,
    required this.imageUrl,
  });

  final String id;
  final String name;
  final String setId;
  final String setName;
  final String number;
  final String rarity;
  final String? imageUrl;

  Map<String, Object?> get attributes => {
        'setId': setId,
        'number': number,
        'rarity': rarity,
        'imageUrl': imageUrl,
      };
}

class SeedModel {
  const SeedModel({
    required this.name,
    required this.version,
    required this.threshold,
    required this.accuracy,
    required this.metrics,
  });

  final String name;
  final String version;
  final double threshold;

  /// Share of real test photos matched to the right card.
  final double accuracy;
  final Map<String, Object?> metrics;
}

class CardSeed {
  const CardSeed({required this.cards, required this.model});

  final List<SeedCard> cards;
  final SeedModel model;
}

/// Nothing was seeded; [message] says why and is safe to print.
class SeedError implements Exception {
  const SeedError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Reads the model folder, then looks every card up in TCGdex.
Future<CardSeed> loadSeed({
  required Directory modelDir,
  required File results,
  required http.Client client,
  required Uri baseUrl,
  Duration backoff = const Duration(seconds: 1),
}) async {
  final labels = _readJson(File.fromUri(modelDir.uri.resolve('labels.json')));
  final matcher = _readJson(File.fromUri(modelDir.uri.resolve('matcher.json')));
  final trained = _readJson(results);

  final ids = labels['card_ids'];
  if (ids is! List || ids.isEmpty || ids.any((id) => id is! String)) {
    throw const SeedError('labels.json has no card_ids');
  }
  final model = _readModel(matcher, trained);

  final cards = <SeedCard>[];
  for (final id in ids.cast<String>().toSet()) {
    cards.add(await _fetchCard(client, baseUrl, id, backoff));
  }
  return CardSeed(cards: cards, model: model);
}

Map<String, dynamic> _readJson(File file) {
  final name = file.uri.pathSegments.last;
  try {
    final data = jsonDecode(file.readAsStringSync());
    if (data is Map<String, dynamic>) return data;
  } on FileSystemException {
    throw SeedError('$name could not be read');
  } on FormatException {
    // Reported below.
  }
  throw SeedError('$name is not valid JSON');
}

SeedModel _readModel(
    Map<String, dynamic> matcher, Map<String, dynamic> trained) {
  final full = matcher['model_version'];
  final threshold = matcher['threshold'];
  // card-matcher-v0.3.0 -> card-matcher, v0.3.0
  final parts = full is String ? RegExp(r'^(.+)-(v.+)$').firstMatch(full) : null;
  if (parts == null || threshold is! num) {
    throw const SeedError('matcher.json has no model_version or threshold');
  }
  if (trained['model_version'] != full) {
    throw SeedError('training_results.json is not for $full');
  }
  final accuracy = trained['test_top1'];
  if (accuracy is! num) {
    throw const SeedError('training_results.json has no test_top1');
  }
  final wanted = RegExp(r'^(val_|test_|stress_)|^(eval_source|card_count)$');
  return SeedModel(
    name: parts[1]!,
    version: parts[2]!,
    threshold: threshold.toDouble(),
    accuracy: accuracy.toDouble(),
    metrics: {
      for (final MapEntry(:key, :value) in trained.entries)
        if (wanted.hasMatch(key) && (value is num || value is String))
          key: value,
    },
  );
}

Future<SeedCard> _fetchCard(
    http.Client client, Uri baseUrl, String id, Duration backoff) async {
  final url =
      baseUrl.replace(pathSegments: [...baseUrl.pathSegments, 'cards', id]);
  for (var attempt = 0;; attempt++) {
    http.Response? response;
    Object? problem;
    try {
      response = await client.get(url).timeout(const Duration(seconds: 10));
    } on Exception catch (e) {
      problem = e.runtimeType; // unreachable or too slow; try again
    }
    if (response?.statusCode == 200) return _parseCard(id, response!);
    if (response?.statusCode == 404) throw SeedError('TCGdex has no card $id');
    if (attempt == 3) {
      throw SeedError('TCGdex did not answer for card $id '
          '(${problem ?? 'HTTP ${response?.statusCode}'})');
    }
    await Future<void>.delayed(backoff * (1 << attempt));
  }
}

SeedCard _parseCard(String id, http.Response response) {
  try {
    final card =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final set = card['set'] as Map<String, dynamic>;
    final image = card['image'] as String?;
    return SeedCard(
      id: id,
      name: card['name'] as String,
      setId: set['id'] as String,
      setName: set['name'] as String,
      number: '${card['localId']}',
      rarity: card['rarity'] as String? ?? '',
      imageUrl: image == null ? null : '$image/high.png',
    );
  } on Object {
    throw SeedError('TCGdex sent an unexpected answer for card $id');
  }
}

/// Writes a seed as an account that may add cards (`app_admin`). Everything
/// is one transaction, so a failure changes nothing.
class CardSeeder {
  CardSeeder(this.config, {this.timeout = const Duration(minutes: 2)});

  final DbConfig config;
  final Duration timeout;

  Future<void> write(CardSeed seed) => withMySql(
        config,
        timeout,
        (conn) => conn.transactional((conn) async {
          for (final card in seed.cards) {
            await preparedQuery(
              conn,
              'INSERT INTO objects (label, display_name, category, attributes) '
              'VALUES (?, ?, ?, ?) AS new ON DUPLICATE KEY UPDATE '
              'display_name = new.display_name, category = new.category, '
              'attributes = new.attributes',
              [card.id, card.name, card.setName, jsonEncode(card.attributes)],
            );
          }
          // Only one version can be active, so the others are switched off.
          final model = seed.model;
          await preparedQuery(
            conn,
            'UPDATE model_versions SET is_active = FALSE '
            'WHERE is_active AND NOT (name = ? AND version = ?)',
            [model.name, model.version],
          );
          await preparedQuery(
            conn,
            'INSERT INTO model_versions '
            '(name, version, accuracy, metrics, confidence_threshold, is_active) '
            'VALUES (?, ?, ?, ?, ?, TRUE) AS new ON DUPLICATE KEY UPDATE '
            'accuracy = new.accuracy, metrics = new.metrics, '
            'confidence_threshold = new.confidence_threshold, is_active = TRUE',
            [
              model.name,
              model.version,
              model.accuracy.toStringAsFixed(4),
              jsonEncode(model.metrics),
              model.threshold.toStringAsFixed(4),
            ],
          );
        }),
        onError: (e) => SeedError(mySqlReason(e, config)),
      );
}

Future<void> main(List<String> args) async {
  String? option(String name) {
    final at = args.indexOf(name);
    return at == -1 || at + 1 >= args.length ? null : args[at + 1];
  }

  final modelDir = option('--model-dir');
  final results = option('--results');
  if (modelDir == null || results == null) {
    stderr.writeln('Usage: dart run auth_server/bin/seed_cards.dart '
        '--model-dir <folder> --results <training_results.json>');
    exit(64);
  }

  final client = http.Client();
  try {
    final env = loadEnv(
        Platform.environment, File.fromUri(Platform.script.resolve('../.env')));
    final db = DbConfig.fromEnv({
      ...env,
      'DB_USER': env['SEED_DB_USER'] ?? 'app_admin',
      'DB_PASSWORD': env['SEED_DB_PASSWORD'] ?? '',
    });
    if (db == null) throw const SeedError('DB_HOST is not set');
    final api = env['CARD_API_BASE_URL'] ?? '';
    final seed = await loadSeed(
      modelDir: Directory(modelDir).absolute,
      results: File(results).absolute,
      client: client,
      baseUrl: Uri.parse(api.isEmpty ? _defaultCardApi : api),
    );
    await CardSeeder(db).write(seed);
    stdout.writeln('Seeded ${seed.cards.length} cards; active model: '
        '${seed.model.name} ${seed.model.version}');
  } on SeedError catch (e) {
    stderr.writeln('Nothing was seeded: $e');
    exitCode = 1;
  } on FormatException catch (e) {
    final reason = e.message == 'DB_PASSWORD is not set'
        ? 'SEED_DB_PASSWORD is not set'
        : e.message;
    stderr.writeln('Nothing was seeded: $reason');
    exitCode = 1;
  } finally {
    client.close();
  }
}
