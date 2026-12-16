import 'dart:convert';
import 'dart:io' show FileSystemException, stderr;

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:flutter_application_1/screens/auth/user_store.dart';
import 'package:mysql_client/mysql_client.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import 'auth_token.dart';
import 'db_config.dart';
import 'mysql_connection.dart';
import 'scan_store.dart';

/// One saved scan (Story #56). The card fields are null when the card wasn't
/// recognised.
class HistoryScan {
  const HistoryScan({
    required this.id,
    required this.createdAt,
    this.cardId,
    this.cardName,
    this.setName,
    this.number,
    this.confidence,
    this.feedback,
    this.correctedCardId,
    this.correctedCardName,
  });

  final int id;
  final DateTime createdAt;

  /// TCGdex id of the matched card, so the app can show its details (#118).
  final String? cardId;
  final String? cardName;
  final String? setName;
  final String? number;
  final double? confidence;

  /// `correct`, `wrong`, or null when the user gave none (Story #58).
  final String? feedback;

  /// The card the user picked instead, for a wrong answer.
  final String? correctedCardId;
  final String? correctedCardName;

  Map<String, Object?> toJson() => {
        'id': id,
        'cardId': cardId,
        'cardName': cardName,
        'set': setName,
        'number': number,
        'confidence': confidence,
        'feedback': feedback ?? 'none',
        'correctedCard': correctedCardId == null
            ? null
            : {'id': correctedCardId, 'name': correctedCardName},
        'createdAt': createdAt.toUtc().toIso8601String(),
      };
}

/// The last scan of a page; the next page starts after it. Has the time as
/// well as the id, so it still works once that scan is deleted.
class HistoryCursor {
  const HistoryCursor(this.createdAt, this.id);

  static final _format = RegExp(r'^(\d{1,10})_(\d{1,19})$');

  /// Null when [text] isn't a cursor made by [toString].
  static HistoryCursor? tryParse(String text) {
    final match = _format.firstMatch(text);
    final id = match == null ? null : int.tryParse(match[2]!);
    if (id == null) return null;
    return HistoryCursor(
        DateTime.fromMillisecondsSinceEpoch(int.parse(match![1]!) * 1000,
            isUtc: true),
        id);
  }

  final DateTime createdAt;
  final int id;

  int get seconds => createdAt.millisecondsSinceEpoch ~/ 1000;

  @override
  String toString() => '${seconds}_$id';
}

/// A scan's image in `UPLOAD_DIR`.
typedef StoredImage = ({String name, String contentType});

/// The scans of the user with an email. A scan that belongs to someone else
/// is null, the same as one that doesn't exist. Throws [UserStoreUnavailable]
/// when the database can't be reached.
abstract class HistoryStore {
  /// Newest first.
  Future<List<HistoryScan>> list(String email,
      {required int limit, HistoryCursor? before});

  Future<HistoryScan?> find(String email, int id);

  Future<StoredImage?> image(String email, int id);

  /// Deletes a scan with its prediction and feedback, and returns the name of
  /// its image.
  Future<String?> delete(String email, int id);
}

/// The `/api/history` routes. The user always comes from the token. Without a
/// [store] (no database) there is no history to serve.
Handler historyHandler(
    SecretKey jwtSecret, HistoryStore? store, UploadDir? uploads) {
  return (request) {
    final email = emailFromToken(request, jwtSecret);
    if (email == null) return _error(401, 'Invalid or missing token');
    if (store == null || uploads == null) {
      return _error(503, 'Service unavailable');
    }
    return _routes(email, store, uploads).call(request);
  };
}

Router _routes(String email, HistoryStore store, UploadDir uploads) => Router(
        notFoundHandler: (_) => _notFound())
      ..get('/', (Request request) async {
        final query = request.url.queryParameters;
        final limit = int.tryParse(query['limit'] ?? '20');
        if (limit == null || limit < 1 || limit > 50) {
          return _error(400, 'limit must be 1 to 50');
        }
        final text = query['before'];
        final before = text == null ? null : HistoryCursor.tryParse(text);
        if (text != null && before == null) {
          return _error(400, 'before is not valid');
        }
        // One more than asked for shows whether there is a next page.
        final found = await store.list(email, limit: limit + 1, before: before);
        final scans = found.take(limit).toList();
        return _json(200, {
          'scans': scans,
          'next': found.length > limit
              ? '${HistoryCursor(scans.last.createdAt, scans.last.id)}'
              : null,
        });
      })
      ..get('/<id|[0-9]+>', (Request request, String id) async {
        final scan = await _withId(id, (id) => store.find(email, id));
        return scan == null ? _notFound() : _json(200, scan);
      })
      ..get('/<id|[0-9]+>/image', (Request request, String id) async {
        final image = await _withId(id, (id) => store.image(email, id));
        final bytes = image == null ? null : await uploads.read(image.name);
        if (bytes == null) return _notFound();
        return Response.ok(bytes, headers: {
          'content-type': image!.contentType,
          'cache-control': 'private, no-store',
        });
      })
      ..delete('/<id|[0-9]+>', (Request request, String id) async {
        final image = await _withId(id, (id) => store.delete(email, id));
        if (image == null) return _notFound();
        try {
          await uploads.delete(image);
        } on FileSystemException catch (e) {
          // The scan itself is already gone.
          stderr.writeln('history: image not deleted: $e');
        }
        return Response(204);
      });

/// Null when [id] is too big to be one.
Future<T?> _withId<T>(String id, Future<T?> Function(int id) body) async {
  final value = int.tryParse(id);
  return value == null ? null : body(value);
}

Response _notFound() => _error(404, 'Scan not found');

Response _error(int status, String message) => _json(status, {'error': message});

Response _json(int status, Object body) => Response(
      status,
      body: jsonEncode(body),
      headers: {'content-type': 'application/json'},
    );

/// Scans in MySQL, reached as `app_api`. Every query is a prepared statement
/// limited to the user in the token.
class MySqlHistoryStore implements HistoryStore {
  MySqlHistoryStore(this.config, {this.timeout = const Duration(seconds: 5)});

  final DbConfig config;
  final Duration timeout;

  static const _mine = 'user_id = (SELECT id FROM users WHERE email = ?)';

  /// `scan_history` has no set or number, so its prediction's card adds them.
  static const _select = 'SELECT h.scan_id, h.predicted_object, h.confidence, '
      'h.feedback_is_correct, UNIX_TIMESTAMP(h.scanned_at) AS scanned_seconds, '
      "o.label AS card_id, o.category, o.attributes->>'\$.number' AS card_number, "
      'co.label AS corrected_id, co.display_name AS corrected_name '
      'FROM scan_history h '
      'LEFT JOIN predictions p ON p.id = (SELECT MAX(p2.id) FROM predictions p2 '
      'WHERE p2.scan_id = h.scan_id AND p2.rank_position = 1) '
      'LEFT JOIN objects o ON o.id = p.object_id '
      'LEFT JOIN feedback f ON f.prediction_id = p.id AND f.user_id = h.user_id '
      'LEFT JOIN objects co ON co.id = f.corrected_object_id '
      'WHERE h.$_mine';

  Future<T> _run<T>(Future<T> Function(MySQLConnection conn) body) =>
      withMySql(config, timeout, body,
          onError: (e) => UserStoreUnavailable(mySqlReason(e, config)));

  static String _normalize(String email) => email.trim().toLowerCase();

  static HistoryScan _scan(ResultSetRow row) {
    final confidence = row.colByName('confidence');
    return HistoryScan(
      id: int.parse(row.colByName('scan_id')!),
      cardId: row.colByName('card_id'),
      cardName: row.colByName('predicted_object'),
      setName: row.colByName('category'),
      number: row.colByName('card_number'),
      confidence: confidence == null ? null : double.parse(confidence),
      feedback: switch (row.colByName('feedback_is_correct')) {
        null => null,
        '0' => 'wrong',
        _ => 'correct',
      },
      correctedCardId: row.colByName('corrected_id'),
      correctedCardName: row.colByName('corrected_name'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
          int.parse(row.colByName('scanned_seconds')!) * 1000,
          isUtc: true),
    );
  }

  @override
  Future<List<HistoryScan>> list(String email,
          {required int limit, HistoryCursor? before}) =>
      _run((conn) async {
        final result = await preparedQuery(
          conn,
          '$_select '
          '${before == null ? '' : 'AND (h.scanned_at < FROM_UNIXTIME(?) OR '
              '(h.scanned_at = FROM_UNIXTIME(?) AND h.scan_id < ?)) '}'
          // LIMIT can't take a text parameter; limit is always an int.
          'ORDER BY h.scanned_at DESC, h.scan_id DESC LIMIT $limit',
          [
            _normalize(email),
            if (before != null) ...[
              '${before.seconds}',
              '${before.seconds}',
              '${before.id}',
            ],
          ],
        );
        return result.rows.map(_scan).toList();
      });

  @override
  Future<HistoryScan?> find(String email, int id) => _run((conn) async {
        final result = await preparedQuery(
            conn, '$_select AND h.scan_id = ?', [_normalize(email), '$id']);
        return result.rows.map(_scan).firstOrNull;
      });

  @override
  Future<StoredImage?> image(String email, int id) => _run((conn) async {
        final result = await preparedQuery(
          conn,
          'SELECT image_path, image_mime_type FROM scans WHERE $_mine AND id = ?',
          [_normalize(email), '$id'],
        );
        final row = result.rows.firstOrNull;
        return row == null
            ? null
            : (
                name: row.colByName('image_path')!,
                contentType: row.colByName('image_mime_type')!,
              );
      });

  @override
  Future<String?> delete(String email, int id) =>
      _run((conn) => conn.transactional((conn) async {
            final params = [_normalize(email), '$id'];
            final scan = await preparedQuery(
              conn,
              'SELECT image_path FROM scans WHERE $_mine AND id = ? FOR UPDATE',
              params,
            );
            // Its prediction and feedback go with it (ON DELETE CASCADE).
            await preparedQuery(
                conn, 'DELETE FROM scans WHERE $_mine AND id = ?', params);
            return scan.rows.firstOrNull?.colByName('image_path');
          }));
}
