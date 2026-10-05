import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart';
import 'package:shelf_router/shelf_router.dart';
import 'dart:convert';
import 'package:auth_server/user_store.dart';
import 'package:bcrypt/bcrypt.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';

late final SecretKey _jwtSecret;

final _userStore = InMemoryUserStore();

// Routing
final _router = Router()
  ..get('/', _rootHandler)
  ..get('/echo/<message>', _echoHandler)
  ..post('/register', _registerHandler)
  ..post('/login', _loginHandler)
  ..get('/me', _meHandler);

Response _rootHandler(Request req) {
  return Response.ok(jsonEncode({'message': 'Hello, World!'})); // Boot up placeholder text
}

Future<Response> _registerHandler(Request req) async {
  final bodyString = await req.readAsString();
  final data = jsonDecode(bodyString);
  print(data); // Log the received data for debugging

  final email = data['email'] as String?;
  final name = data['name'] as String?;
  final password = data['password'] as String?;

  if (password == null || password.isEmpty || email == null || email.isEmpty || name == null || name.isEmpty)
  {
    return Response.badRequest(body: jsonEncode({'error': 'All fields are required'}));
  }

  if (await _userStore.exists(email))
  {
    return Response(409, body: jsonEncode({'error': 'Could not register'}));
  }

  final hashedPassword = BCrypt.hashpw(password, BCrypt.gensalt());
  await _userStore.save(email, hashedPassword);

  return Response.ok(jsonEncode({'message': 'Registered successfully'})); //Placeholder text
}

Future<Response> _loginHandler(Request req) async {
  final bodyString = await req.readAsString();
  final data = jsonDecode(bodyString);
  print(data); // Log the received data for debugging

  final email = data['email'] as String?;
  final password = data['password'] as String?;

  if (password == null || password.isEmpty || email == null || email.isEmpty)
  {
    return Response.badRequest(body: jsonEncode({'error': 'All fields are required'}));
  }

  final storedPassword = await _userStore.getPasswordHash(email);

  if (storedPassword == null || !BCrypt.checkpw(password, storedPassword)) 
  {
    return Response.unauthorized(jsonEncode({'error': 'Invalid credentials'}));
  }

  final jwt = JWT(
    {
      'email': email,
      'iat': DateTime.now().millisecondsSinceEpoch,
    },
  );

  final token = jwt.sign(_jwtSecret, expiresIn: Duration(hours: 1));

  return Response.ok(jsonEncode({'message': 'Logged in successfully', 'token': token}));
}

Response _meHandler(Request req) {
  final authHeader = req.headers['authorization'];

  if (authHeader == null) {
    return Response.unauthorized(
      jsonEncode({'error': 'Missing authorization header'}),
    );
  }

  if (!authHeader.startsWith('Bearer ')) {
    return Response.unauthorized(
      jsonEncode({'error': 'Invalid authorization header'}),
    );
  }

  final token = authHeader.substring(7); // strips "Bearer "

  try {
    final jwt = JWT.verify(token, _jwtSecret);
    final email = jwt.payload['email'];
    return Response.ok(jsonEncode({'email': email}));
  } on JWTExpiredException {
    return Response.unauthorized(jsonEncode({'error': 'Token expired'}));
  } on JWTException catch (_) {
    return Response.unauthorized(jsonEncode({'error': 'Invalid token'}));
  }
}

Response _echoHandler(Request request) {
  final message = request.params['message'];
  return Response.ok(jsonEncode({'message': '$message\n'}));
}

void main(List<String> args) async {
  _jwtSecret = SecretKey(Platform.environment['JWT_SECRET'] ?? 'dev-only-fallback-secret-change-me');

  // Use any available host or container IP (usually `0.0.0.0`)
  final ip = InternetAddress.anyIPv4;

  // Configure a pipeline that logs requests
  final handler = Pipeline()
      .addMiddleware(logRequests())
      .addHandler(_router.call);

  // Reads PORT from the environment if set, otherwise defaults to 8080
  final port = int.parse(Platform.environment['PORT'] ?? '8080');
  final server = await serve(handler, ip, port);
  print('Server listening on port ${server.port}');
}