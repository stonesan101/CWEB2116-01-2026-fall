import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:flutter_application_1/screens/auth/user_store.dart';
import 'package:shelf/shelf.dart';

import 'auth_token.dart';
import 'db_config.dart';
import 'identify.dart' show GuestRateLimiter;
import 'mysql_connection.dart';

enum FeedbackSaved { created, updated }

/// The corrected card isn't in `objects`.
class UnknownCard implements Exception {
  const UnknownCard();
}

/// "Was this correct?" answers (Story #58). Throws [UserStoreUnavailable]
/// when the database can't be reached.
abstract class FeedbackStore {
  /// Null when the scan isn't the user's, doesn't exist, or has no
  /// prediction to rate. Throws [UnknownCard].
  Future<FeedbackSaved?> save(String email, int scanId,
      {required bool isCorrect, String? correctedCardId});
}

/// `POST /api/feedback` with `{scanId, isCorrect, correctedCardId?}`. The user
/// always comes from the token, and anything else in the body is ignored.
Handler feedbackHandler(SecretKey jwtSecret, FeedbackStore? store,
    {GuestRateLimiter? limiter}) {
  final perUser = limiter ?? GuestRateLimiter(maxRequests: 30);
  return (request) async {
    final email = emailFromToken(request, jwtSecret)?.trim().toLowerCase();
    if (email == null) return _error(401, 'Invalid or missing token');
    if (store == null) return _error(503, 'Service unavailable');
    if (!perUser.allow(email)) {
      return _error(429, 'Too many answers. Please wait a minute.');
    }

    Object? body;
    try {
      body = jsonDecode(await request.readAsString());
    } on FormatException {
      body = null;
    }
    final scanId = body is Map ? body['scanId'] : null;
    final isCorrect = body is Map ? body['isCorrect'] : null;
    final cardId = body is Map ? body['correctedCardId'] : null;
    if (scanId is! int || scanId < 1 || isCorrect is! bool) {
      return _error(400, 'scanId (a positive number) and isCorrect are required');
    }
    if (cardId != null &&
        (isCorrect || cardId is! String || cardId.isEmpty || cardId.length > 100)) {
      return _error(400, 'correctedCardId is only for a wrong answer');
    }

    final FeedbackSaved? saved;
    try {
      saved = await store.save(email, scanId,
          isCorrect: isCorrect, correctedCardId: cardId as String?);
    } on UnknownCard {
      return _error(400, 'correctedCardId is not a known card');
    }
    if (saved == null) return _error(404, 'Scan not found');
    return _json(saved == FeedbackSaved.created ? 201 : 200, {
      'scanId': scanId,
      'feedback': isCorrect ? 'correct' : 'wrong',
      'correctedCardId': cardId,
    });
  };
}

Response _error(int status, String message) => _json(status, {'error': message});

Response _json(int status, Object body) => Response(status,
    body: jsonEncode(body), headers: {'content-type': 'application/json'});

/// Feedback in MySQL, reached as `app_api`, which can't touch the review
/// columns. Every query is a prepared statement limited to the token's user.
class MySqlFeedbackStore implements FeedbackStore {
  MySqlFeedbackStore(this.config, {this.timeout = const Duration(seconds: 5)});

  final DbConfig config;
  final Duration timeout;

  @override
  Future<FeedbackSaved?> save(String email, int scanId,
          {required bool isCorrect, String? correctedCardId}) =>
      withMySql(
        config,
        timeout,
        (conn) => conn.transactional((conn) async {
          // The scan's newest top prediction, the one History shows.
          final prediction = (await preparedQuery(
            conn,
            'SELECT p.id, s.user_id FROM scans s JOIN predictions p '
            'ON p.scan_id = s.id AND p.rank_position = 1 '
            'WHERE s.id = ? AND s.user_id = (SELECT id FROM users WHERE email = ?) '
            'ORDER BY p.id DESC LIMIT 1',
            ['$scanId', email],
          ))
              .rows
              .firstOrNull;
          if (prediction == null) return null;

          String? objectId;
          if (correctedCardId != null) {
            objectId = (await preparedQuery(conn,
                    'SELECT id FROM objects WHERE label = ?', [correctedCardId]))
                .rows
                .firstOrNull
                ?.colByName('id');
            if (objectId == null) throw const UnknownCard();
          }

          // 1 row affected: inserted. 2: changed. 0: the same answer again.
          final result = await preparedQuery(
            conn,
            'INSERT INTO feedback '
            '(prediction_id, user_id, is_correct, corrected_object_id) '
            'VALUES (?, ?, ?, ?) AS new ON DUPLICATE KEY UPDATE '
            'is_correct = new.is_correct, '
            'corrected_object_id = new.corrected_object_id',
            [
              prediction.colByName('id'),
              prediction.colByName('user_id'),
              isCorrect ? '1' : '0',
              objectId,
            ],
          );
          return result.affectedRows == BigInt.one
              ? FeedbackSaved.created
              : FeedbackSaved.updated;
        }),
        onError: (e) =>
            e is UnknownCard ? e : UserStoreUnavailable(mySqlReason(e, config)),
      );
}
