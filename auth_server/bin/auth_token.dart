import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:shelf/shelf.dart';

/// The email in a valid bearer token, or null.
String? emailFromToken(Request req, SecretKey jwtSecret) {
  final authHeader = req.headers['authorization'];
  if (authHeader == null || !authHeader.startsWith('Bearer ')) return null;
  try {
    final payload = JWT.verify(authHeader.substring(7), jwtSecret).payload;
    final email = payload is Map ? payload['email'] : null;
    return email is String ? email : null;
  } on JWTException {
    return null;
  }
}
