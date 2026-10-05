import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';

/// Talks to the real auth_server over HTTP, storing the JWT securely
/// on the device between app runs.
class HttpAuthService implements AuthService {
  HttpAuthService({required this.baseUrl});

  /// e.g. 'http://localhost:8080' for local dev.
  final String baseUrl;

  static const _tokenKey = 'auth_token';
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> logIn(String email, String password) async {
    final http.Response response;
    try {
      response = await http.post(
        Uri.parse('$baseUrl/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email, 'password': password}),
      );
    } catch (_) {
      return 'Could not reach the server. Check your connection.';
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      return data['error'] as String? ?? 'Invalid credentials';
    }

    final token = data['token'] as String?;
    if (token == null) {
      return 'Login succeeded but no token was returned';
    }

    await _storage.write(key: _tokenKey, value: token);
    return null; // success
  }

  @override
  Future<String?> register(String name, String email, String password) async {
    final http.Response response;
    try {
      response = await http.post(
        Uri.parse('$baseUrl/register'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'name': name, 'email': email, 'password': password}),
      );
    } catch (_) {
      return 'Could not reach the server. Check your connection.';
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode != 200) {
      return data['error'] as String? ?? 'Could not register';
    }

    return null; // success
  }

  @override
  Future<void> signOut() async {
    await _storage.delete(key: _tokenKey);
  }

  /// Reads the currently stored token, if any. Useful for checking
  /// whether the user is already logged in on app start, and for
  /// attaching to future authenticated requests (e.g. GET /me).
  Future<String?> getToken() async {
    return _storage.read(key: _tokenKey);
  }
}