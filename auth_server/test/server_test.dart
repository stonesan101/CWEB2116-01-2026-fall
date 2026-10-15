import 'dart:io';
import 'dart:convert';

import 'package:http/http.dart';
import 'package:test/test.dart';

void main() {
  final port = '8080';
  final host = 'http://localhost:$port';
  late Process p;

  setUp(() async {
    p = await Process.start(
      'dart',
      ['run', 'bin/server.dart'],
      environment: {'PORT': port},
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
}
