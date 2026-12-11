import 'dart:io';
import 'dart:convert';

import 'package:http/http.dart';
import 'package:test/test.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';

void main() {
  final port = '8080';
  final host = 'http://localhost:$port';
  late Process p;

  // Must match the server's JWT secret so T7's minted token verifies the
  // same way a real one would. The server falls back to this same default
  // when JWT_SECRET isn't set in the environment (see bin/server.dart).
  final jwtSecret = SecretKey(
    Platform.environment['JWT_SECRET'] ?? 'dev-only-fallback-secret-change-me',
  );

  // A fresh server (and therefore a fresh, empty in-memory user store) is
  // started before every single test, so each test can register its own
  // throwaway account without colliding with another test's data.
  setUp(() async {
    p = await Process.start(
      'dart',
      ['run', 'bin/server.dart'],
      // An empty DB_HOST keeps this server's users in memory even when an
      // auth_server/.env points at MySQL (Story #12).
      environment: {'PORT': port, 'DB_HOST': ''},
      // dart test is normally invoked from the project root
      // (dart test auth_server/test/server_test.dart), so 'bin/server.dart'
      // must be resolved relative to auth_server/, not the current working
      // directory, or the server process fails to start and
      // `await p.stdout.first` throws "Bad state: No element".
      workingDirectory: 'auth_server',
    );
    // Wait for server to start and print to stdout.
    await p.stdout.first;
  });

  tearDown(() => p.kill());

  test('Health is read-only (POST is refused)', () async {
    final response = await post(Uri.parse('$host/api/health'));

    // Only GET is registered for /api/health, so other methods aren't found.
    expect(response.statusCode, 404);
  });

    test('Health returns status, version and checks', () async {
    final response = await get(Uri.parse('$host/api/health'));

    // 200 when every configured dependency is up; 503 if one is down
    // (e.g. DB_HOST is set in .env but MySQL isn't running).
    expect(response.statusCode, anyOf(200, 503));

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    expect(data.keys, containsAll(['status', 'version', 'checks']));
    expect(['ok', 'degraded'], contains(data['status']));

    final checks = data['checks'] as Map<String, dynamic>;
    expect(['ok', 'down', 'not_configured'], contains(checks['database']));
    expect(['ok', 'down', 'not_configured'], contains(checks['cardMatcher']));
  });

  test('Root', () async {
    final response = await get(Uri.parse('$host/'));
    expect(response.statusCode, 200);
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    expect(data['message'], 'Hello, World!');
  });

  test('Echo', () async {
    final response = await get(Uri.parse('$host/echo/hello'));
    expect(response.statusCode, 200);
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    expect(data['message'], 'hello\n');
  });

  test('404', () async {
    final response = await get(Uri.parse('$host/foobar'));
    expect(response.statusCode, 404);
  });

  // ---------------------------------------------------------------------
  // T1-T3: register + login with valid credentials
  //   AC1 - login endpoint exists, AC2 - credentials validated,
  //   AC3 - a JWT is returned
  // ---------------------------------------------------------------------
  test('T1-T3: register and log in with valid credentials returns a token', () async {
    final email = 'qa.test@example.com';
    final password = 'Test1234!';

    final registerResp = await post(
      Uri.parse('$host/register'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'name': 'QA Test', 'email': email, 'password': password}),
    );
    expect(registerResp.statusCode, 200); // T1: endpoint responds, not 404

    final loginResp = await post(
      Uri.parse('$host/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );
    expect(loginResp.statusCode, 200); // T2: valid credentials accepted
    final loginData = jsonDecode(loginResp.body) as Map<String, dynamic>;
    expect(loginData['token'], isNotNull); // T3: a JWT is returned
    expect((loginData['token'] as String).isNotEmpty, isTrue);
    expect(loginData['name'], 'QA Test');
  });

  // ---------------------------------------------------------------------
  // T5 / S1: GET /me with a valid token, then with no token
  //   AC5 - protected endpoint validates token, SR3 - 401 when unauthorized
  // ---------------------------------------------------------------------
  test('T5: GET /me with a valid token returns 200 and the user email', () async {
    final email = 'qa.test@example.com';
    final password = 'Test1234!';
    await post(
      Uri.parse('$host/register'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'name': 'QA Test', 'email': email, 'password': password}),
    );
    final loginResp = await post(
      Uri.parse('$host/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );
    final token = (jsonDecode(loginResp.body) as Map<String, dynamic>)['token'] as String;

    final meResp = await get(
      Uri.parse('$host/me'),
      headers: {'Authorization': 'Bearer $token'},
    );
    expect(meResp.statusCode, 200);
    final meData = jsonDecode(meResp.body) as Map<String, dynamic>;
    expect(meData['email'], email);
  });

  test('S1: GET /me with no Authorization header returns 401', () async {
    final meResp = await get(Uri.parse('$host/me'));
    expect(meResp.statusCode, 401);
  });

  // ---------------------------------------------------------------------
  // T6 / N1: login with a correct email but a wrong password
  //   AC6 - invalid login rejected
  // ---------------------------------------------------------------------
  test('T6/N1: login with the correct email but wrong password is rejected', () async {
    final email = 'qa.test@example.com';
    final password = 'Test1234!';
    await post(
      Uri.parse('$host/register'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'name': 'QA Test', 'email': email, 'password': password}),
    );

    final badLoginResp = await post(
      Uri.parse('$host/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': 'WrongPassword!'}),
    );
    expect(badLoginResp.statusCode, 401);
    final data = jsonDecode(badLoginResp.body) as Map<String, dynamic>;
    expect(data['error'], isNotNull);
  });

  // ---------------------------------------------------------------------
  // N2: a tampered token against /me
  //   AC7 (token integrity half) - signature verification
  // ---------------------------------------------------------------------
  test('N2: a tampered token is rejected with 401', () async {
    final email = 'qa.test@example.com';
    final password = 'Test1234!';
    await post(
      Uri.parse('$host/register'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'name': 'QA Test', 'email': email, 'password': password}),
    );
    final loginResp = await post(
      Uri.parse('$host/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );
    final token = (jsonDecode(loginResp.body) as Map<String, dynamic>)['token'] as String;
    final tampered = '${token.substring(0, token.length - 5)}AAAAA';

    final meResp = await get(
      Uri.parse('$host/me'),
      headers: {'Authorization': 'Bearer $tampered'},
    );
    expect(meResp.statusCode, 401);
  });

  // ---------------------------------------------------------------------
  // T7: an expired token against /me
  //   AC7 (expiry half) - expired tokens are rejected
  //
  // Mints a token the same way the server does, but with a 1-second expiry
  // instead of 1 hour, using the same secret the server falls back to. This
  // exercises the real JWT.verify()/JWTExpiredException path without
  // waiting an actual hour.
  // ---------------------------------------------------------------------
  test('T7: an expired token is rejected with 401', () async {
    final jwt = JWT({
      'email': 'qa.test@example.com',
      'iat': DateTime.now().millisecondsSinceEpoch,
    });
    final shortLivedToken = jwt.sign(jwtSecret, expiresIn: const Duration(seconds: 1));

    await Future.delayed(const Duration(seconds: 2)); // let it actually expire

    final meResp = await get(
      Uri.parse('$host/me'),
      headers: {'Authorization': 'Bearer $shortLivedToken'},
    );
    expect(meResp.statusCode, 401);
    final data = jsonDecode(meResp.body) as Map<String, dynamic>;
    expect(data['error'], 'Token expired');
  }, timeout: const Timeout(Duration(seconds: 15)));

  // ---------------------------------------------------------------------
  // S2: GET /admin as a non-admin user
  //   SR4 - forbidden access returns 403
  // ---------------------------------------------------------------------
  test('S2: GET /admin as a non-admin user returns 403', () async {
    final email = 'qa.test@example.com';
    final password = 'Test1234!';
    await post(
      Uri.parse('$host/register'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'name': 'QA Test', 'email': email, 'password': password}),
    );
    final loginResp = await post(
      Uri.parse('$host/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );
    final token = (jsonDecode(loginResp.body) as Map<String, dynamic>)['token'] as String;

    // The test server is started with no ADMIN_EMAILS set, so this account
    // is never an admin.
    final adminResp = await get(
      Uri.parse('$host/admin'),
      headers: {'Authorization': 'Bearer $token'},
    );
    expect(adminResp.statusCode, 403);
  });

  // T4 and T8 are app-level behaviors (secure storage across a real app
  // relaunch, and the Home screen's guest fallback after sign-out) and
  // aren't exercised by this backend test file - they stay manual/UI tests.
}