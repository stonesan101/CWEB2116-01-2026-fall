import 'dart:convert';
import 'dart:io' show stderr;

import 'package:shelf/shelf.dart';

import 'package:flutter_application_1/screens/auth/user_store.dart';

/// Turns user-store failures into safe JSON responses (Story #12): a
/// database problem becomes 503 and a duplicate email becomes 409. The
/// details go to the server log only, never to the client.
Middleware handleStoreErrors({void Function(String line)? log}) {
  final write = log ?? stderr.writeln;
  return (Handler inner) => (Request request) async {
        try {
          return await inner(request);
        } on UserStoreUnavailable catch (e) {
          write('user store unavailable: ${e.reason}');
          return _json(503, 'Service unavailable');
        } on DuplicateEmail {
          return _json(409, 'Could not register');
        }
      };
}

Response _json(int status, String error) => Response(
      status,
      body: jsonEncode({'error': error}),
      headers: {'content-type': 'application/json'},
    );
