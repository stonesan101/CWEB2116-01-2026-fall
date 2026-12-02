import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// What a health check found.
enum HealthStatus { healthy, unreachable, timeout, invalidResponse }

/// Asks our backend (auth_server) whether it is running, using GET /health.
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
          await _client.get(baseUrl.resolve('/health')).timeout(timeout);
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
      if (data is Map && data['status'] == 'healthy') {
        return HealthStatus.healthy;
      }
      return HealthStatus.invalidResponse;
    } on FormatException {
      return HealthStatus.invalidResponse;
    }
  }
}