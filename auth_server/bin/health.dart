import 'package:shelf/shelf.dart';

/// One dependency's state. In JSON: "ok", "down", "not_configured".
enum CheckState { ok, down, notConfigured }

/// What one check found. modelVersion is only used by the card matcher.
class DependencyResult {
  const DependencyResult(this.state, {this.modelVersion});
  final CheckState state;
  final String? modelVersion;
}

/// Runs one check. A null check means "not configured".
typedef DependencyCheck = Future<DependencyResult> Function();

class HealthService {
  HealthService({
    DependencyCheck? database,      // null = not configured
    DependencyCheck? cardMatcher,   // null = not configured
    String version = '1.0.0',
    Duration checkTimeout = const Duration(seconds: 2),
    Duration cacheFor = const Duration(seconds: 10),
    DateTime Function()? now,       // tests pass a fake clock
  });

  /// Handles GET /api/health.
  Future<Response> handle(Request request) async =>
    Response(501, body: '{"status":"not_implemented"}');
}