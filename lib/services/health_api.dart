import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Something that checks the backend and says how it went.
/// [HealthApi.check] fits this, and tests can pass a fake.
typedef HealthChecker = Future<HealthStatus> Function();

/// The status of a health check.
enum HealthStatus { healthy, unreachable, timeout, invalidResponse }

/// Asks our backend (auth_server) whether it is running, using GET /api/health (#54).
class HealthApi {
  HealthApi({
    required this.baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 5),
  }) : _client = client ?? http.Client();

  /// The backend's address, e.g. Uri.parse(AppConfig.apiBaseUrl).
  final Uri baseUrl;
  final http.Client _client;
  final Duration timeout;

  /// Never throws: every outcome becomes a [HealthStatus].
  Future<HealthStatus> check() async {
    final http.Response response;
    try {
      response =
          await _client.get(baseUrl.resolve('/api/health')).timeout(timeout);
    } on TimeoutException {
      return HealthStatus.timeout;
    } on http.ClientException {
      return HealthStatus.unreachable;
    } catch (_) {
      return HealthStatus.unreachable;
    }

    if (response.statusCode != 200) return HealthStatus.invalidResponse;

    try {
      final data = jsonDecode(response.body);
      if (data is Map && data['status'] == 'ok') {
        return HealthStatus.healthy;
      }
      return HealthStatus.invalidResponse;
    } on FormatException {
      return HealthStatus.invalidResponse;
    }
  }
}