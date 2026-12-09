import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';

/// One dependency's state. In JSON: "ok", "down", "not_configured".
enum CheckState {
  ok('ok'),
  down('down'),
  notConfigured('not_configured');

  const CheckState(this.json);

  /// The word used in the response.
  final String json;
}

/// What one check found. modelVersion is only used by the card matcher.
class DependencyResult {
  const DependencyResult(this.state, {this.modelVersion});
  final CheckState state;
  final String? modelVersion;
}

/// Runs one check. A null check means "not configured".
typedef DependencyCheck = Future<DependencyResult> Function();

/// GET /api/health (Story #54): the server's status plus a check for the
/// database (#12) and the card matcher (#53).
///
/// - Every configured check up: 200, `status: "ok"`.
/// - A configured check down, failing or too slow: 503, `status: "degraded"`,
///   that check `"down"`, the others still reported.
/// - A check that isn't configured (null) is `"not_configured"` and doesn't
///   make the status degraded.
///
/// Checks run at the same time, each limited to [checkTimeout], so a hanging
/// dependency can't hold the request up. Results are kept for [cacheFor] so
/// the endpoint can't be used to hammer the database. The response never
/// includes error text, hosts, ports or usernames: only the words above.
///
/// When the status changes, [log] gets one line for the server operator saying
/// which feature is unavailable (e.g. "card scanning unavailable") or that
/// everything recovered. Users still just see the response above.
class HealthService {
  HealthService({
    this.database,
    this.cardMatcher,
    this.version = '1.0.0',
    this.checkTimeout = const Duration(seconds: 2),
    this.cacheFor = const Duration(seconds: 10),
    DateTime Function()? now,
    this.log,
  }) : _now = now ?? DateTime.now;

  /// Null when DB_HOST isn't set.
  final DependencyCheck? database;

  /// Null when CARD_MATCHER_URL isn't set.
  final DependencyCheck? cardMatcher;

  final String version;
  final Duration checkTimeout;
  final Duration cacheFor;
  final DateTime Function() _now;

  /// Where status changes are reported, e.g. the server's stderr. Optional.
  final void Function(String message)? log;

  /// The status last reported to [log], so it only logs changes.
  String? _lastStatus;

  /// The last answer and when it was worked out. Holding the Future (not
  /// just the result) means requests that arrive while the checks are still
  /// running share them instead of starting their own.
  ({DateTime at, Future<({int code, String body})> answer})? _cached;

  /// Handles GET /api/health.
  Future<Response> handle(Request request) async {
    final now = _now();
    var cached = _cached;
    if (cached == null || now.difference(cached.at) >= cacheFor) {
      cached = (at: now, answer: _check());
      _cached = cached;
    }
    final answer = await cached.answer;
    return Response(
      answer.code,
      body: answer.body,
      headers: const {'content-type': 'application/json'},
    );
  }

  /// Runs both checks at once and builds the response.
  Future<({int code, String body})> _check() async {
    final results = await Future.wait([_run(database), _run(cardMatcher)]);
    final db = results[0];
    final matcher = results[1];

    final degraded = results.any((r) => r.state == CheckState.down);
    _report(degraded, database: db, cardMatcher: matcher);
    final body = jsonEncode({
      'status': degraded ? 'degraded' : 'ok',
      'version': version,
      'checks': {
        'database': db.state.json,
        'cardMatcher': matcher.state.json,
        // Only known while the matcher is up.
        'modelVersion': matcher.state == CheckState.ok
            ? matcher.modelVersion
            : null,
      },
    });
    return (code: degraded ? 503 : 200, body: body);
  }

  /// Tells [log] when the status changes. Names the feature that's affected,
  /// never the error itself.
  void _report(
    bool degraded, {
    required DependencyResult database,
    required DependencyResult cardMatcher,
  }) {
    final status = degraded ? 'degraded' : 'ok';
    final previous = _lastStatus;
    _lastStatus = status;
    if (log == null || status == previous) return;

    if (degraded) {
      final unavailable = [
        if (database.state == CheckState.down)
          'accounts and saved scans unavailable (database down)',
        if (cardMatcher.state == CheckState.down)
          'card scanning unavailable (card matcher down)',
      ];
      log!('Health: degraded: ${unavailable.join('; ')}');
    } else if (previous != null) {
      log!('Health: recovered: every configured dependency is up');
    }
  }

  /// Runs one check. Not configured, failing or too slow never throws: it
  /// becomes a state, and the error itself is dropped so nothing leaks.
  Future<DependencyResult> _run(DependencyCheck? check) async {
    if (check == null) {
      return const DependencyResult(CheckState.notConfigured);
    }
    try {
      return await Future.sync(check).timeout(checkTimeout);
    } catch (_) {
      return const DependencyResult(CheckState.down);
    }
  }
}
