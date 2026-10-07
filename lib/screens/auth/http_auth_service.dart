import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';

class HttpAuthService implements AuthService {
  HttpAuthService({required this.baseUrl});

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
    } catch (e) {
      return 'Could not reach the server. Check your connection.';
    }

    final Map<String, dynamic> data;
    try {
      data = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (e) {
      return 'Unexpected response from server.';
    }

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
    } catch (e) {
      return 'Could not reach the server. Check your connection.';
    }

    final Map<String, dynamic> data;
    try {
      data = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (e) {
      return 'Unexpected response from server.';
    }

    if (response.statusCode != 200) {
      return data['error'] as String? ?? 'Could not register';
    }

    return null; // success
  }

  @override
  Future<void> signOut() async {
    await _storage.delete(key: _tokenKey);
  }

  Future<String?> getToken() async {
    try {
      return await _storage.read(key: _tokenKey);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> isLoggedIn() async {
    final token = await getToken();
    return token != null;
  }
}