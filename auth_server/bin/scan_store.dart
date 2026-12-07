import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'db_config.dart';
import 'identify.dart';
import 'mysql_connection.dart';

/// A scan to store (Story #55). [email] comes from the token, never from the
/// request, and [imagePath] is a name the server made up.
class NewScan {
  const NewScan({
    required this.email,
    required this.imagePath,
    required this.contentType,
    required this.sizeBytes,
    required this.cardId,
    required this.confidence,
  });

  final String email;
  final String imagePath;
  final String contentType;
  final int sizeBytes;

  /// Null when the card wasn't recognised; the scan then has no prediction.
  final String? cardId;
  final double confidence;
}

/// The scan could not be stored. [reason] is for the server log only.
class ScanNotSaved implements Exception {
  const ScanNotSaved(this.reason);

  final String reason;

  @override
  String toString() => 'ScanNotSaved: $reason';
}

/// Stores the rows of a scan and returns its id.
abstract class ScanStore {
  Future<int> insert(NewScan scan);
}

/// The folder uploaded images are kept in, from `UPLOAD_DIR`.
class UploadDir {
  UploadDir._(this._dir);

  final Directory _dir;

  static final _random = Random.secure();
  static const _extensions = {
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/webp': 'webp',
  };

  /// Creates the folder when it is missing. Throws [FormatException] when it
  /// isn't set, isn't writable, or is inside a Git working tree.
  static UploadDir open(String? path) {
    final value = path?.trim() ?? '';
    if (value.isEmpty) throw const FormatException('UPLOAD_DIR is not set');
    final dir = Directory.fromUri(Directory(value).absolute.uri.normalizePath());
    try {
      if (_insideGit(dir)) {
        throw const FormatException('UPLOAD_DIR must be outside Git');
      }
      dir.createSync(recursive: true);
      final probe = File.fromUri(dir.uri.resolve('.${_randomName()}'));
      probe.writeAsStringSync('');
      probe.deleteSync();
    } on FileSystemException {
      throw const FormatException('UPLOAD_DIR is not writable');
    }
    return UploadDir._(dir);
  }

  /// Checks the real location of the part of [dir] that exists, so a link
  /// into a repository counts too.
  static bool _insideGit(Directory dir) {
    var existing = dir;
    while (!existing.existsSync() && existing.parent.path != existing.path) {
      existing = existing.parent;
    }
    var at = Directory(existing.resolveSymbolicLinksSync());
    while (true) {
      // A folder in a clone, a file in a worktree or submodule.
      final git =
          FileSystemEntity.typeSync('${at.path}${Platform.pathSeparator}.git');
      if (git != FileSystemEntityType.notFound) return true;
      if (at.parent.path == at.path) return false;
      at = at.parent;
    }
  }

  static String _randomName() => [
        for (var i = 0; i < 16; i++)
          _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();

  File _file(String name) => File.fromUri(_dir.uri.resolve(name));

  /// Writes [bytes] under a new random name and returns that name.
  Future<String> write(Uint8List bytes, String contentType) async {
    final name = '${_randomName()}.${_extensions[contentType]!}';
    try {
      await _file(name).writeAsBytes(bytes, flush: true);
    } catch (_) {
      await delete(name); // half-written
      rethrow;
    }
    return name;
  }

  Future<void> delete(String name) async {
    final file = _file(name);
    if (await file.exists()) await file.delete();
  }

  /// The photo stored as [name], or null when it is gone. Anything but a name
  /// made by [write] is null too, so this can't reach another file (Story #56).
  Future<Uint8List?> read(String name) async {
    if (!RegExp(r'^[0-9a-f]{32}\.(jpg|png|webp)$').hasMatch(name)) return null;
    try {
      return await _file(name).readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }
}

/// Stores the image and the rows of a scan, or neither.
class ScanSaver {
  ScanSaver(this._uploads, this._store);

  final UploadDir _uploads;
  final ScanStore _store;

  Future<int> save({
    required String email,
    required Uint8List image,
    required String contentType,
    required Classification result,
  }) async {
    final name = await _uploads.write(image, contentType);
    try {
      return await _store.insert(NewScan(
        email: email,
        imagePath: name,
        contentType: contentType,
        sizeBytes: image.length,
        cardId: result.known ? result.cardId : null,
        confidence: result.confidence,
      ));
    } catch (_) {
      await _uploads.delete(name);
      rethrow;
    }
  }
}

/// Scans in MySQL, reached as `app_api`. Every query is a prepared statement.
class MySqlScanStore implements ScanStore {
  MySqlScanStore(this.config, {this.timeout = const Duration(seconds: 5)});

  final DbConfig config;
  final Duration timeout;

  @override
  Future<int> insert(NewScan scan) => withMySql(
        config,
        timeout,
        (conn) => conn.transactional((conn) async {
          final inserted = await preparedQuery(
            conn,
            'INSERT INTO scans '
            '(user_id, image_path, image_mime_type, image_size_bytes, status) '
            "SELECT id, ?, ?, ?, 'completed' FROM users WHERE email = ?",
            [
              scan.imagePath,
              scan.contentType,
              '${scan.sizeBytes}',
              scan.email.trim().toLowerCase(),
            ],
          );
          if (inserted.affectedRows == BigInt.zero) {
            throw const ScanNotSaved('the account in the token is gone');
          }
          final scanId = inserted.lastInsertID.toInt();

          if (scan.cardId != null) {
            final prediction = await preparedQuery(
              conn,
              'INSERT INTO predictions '
              '(scan_id, object_id, model_version_id, confidence) '
              'SELECT ?, o.id, mv.id, ? FROM objects o '
              'JOIN model_versions mv ON mv.is_active '
              'WHERE o.label = ?',
              [
                '$scanId',
                // A cosine score can round to just over 1.
                scan.confidence.clamp(0, 1).toStringAsFixed(4),
                scan.cardId,
              ],
            );
            if (prediction.affectedRows == BigInt.zero) {
              throw ScanNotSaved('card ${scan.cardId} is not in objects, or no '
                  'model version is active; run seed_cards.dart');
            }
          }
          return scanId;
        }),
        onError: (e) =>
            e is ScanNotSaved ? e : ScanNotSaved(mySqlReason(e, config)),
      );
}

/// Reads the active model version's `confidence_threshold`, or null when no
/// version is active (Story #58). Throws when the database can't be reached.
Future<double?> Function() activeConfidenceThreshold(DbConfig config,
        {Duration timeout = const Duration(seconds: 5)}) =>
    () => withMySql(config, timeout, (conn) async {
          final row = (await preparedQuery(conn,
                  'SELECT confidence_threshold FROM model_versions WHERE is_active',
                  []))
              .rows
              .firstOrNull;
          return row == null
              ? null
              : double.parse(row.colByName('confidence_threshold')!);
        }, onError: (e) => ScanNotSaved(mySqlReason(e, config)));
