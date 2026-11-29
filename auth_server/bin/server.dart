import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart';
import 'package:shelf_router/shelf_router.dart';
import 'dart:convert';
import '../../lib/screens/auth/user_store.dart';
import 'package:bcrypt/bcrypt.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'card_matcher.dart';
import 'identify.dart';

late final SecretKey _jwtSecret;

/// Sends scans to the card-recognition service (Story #53).
late final ImageClassifier _classifyCard;

late final InMemoryUserStore _userStore;

/// Guests can scan without logging in, at most 10 times a minute (Story #48).
final _guestLimiter = GuestRateLimiter();

// Routing
final _router = Router()
  ..get('/', _rootHandler)
  ..get('/echo/<message>', _echoHandler)
  ..post('/register', _registerHandler)
  ..post('/login', _loginHandler)
  ..get('/me', _meHandler)
  ..get('/admin', _adminHandler)
  ..post('/api/identify', (Request req) => handleIdentify(req, _jwtSecret,
      classify: _classifyCard, guestLimiter: _guestLimiter));

Response _rootHandler(Request req) {
  return Response.ok(jsonEncode({'message': 'Hello, World!'})); // Boot up placeholder text
}

Future<Response> _registerHandler(Request req) async {
  final Map<String, dynamic> data;
  try
  {
    final bodyString = await req.readAsString();
    data = jsonDecode(bodyString) as Map<String, dynamic>;
  }
  catch (e)
  {
    return Response.badRequest(body: jsonEncode({'error': 'Invalid request body'}));
  }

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
  await _userStore.save(email, hashedPassword, name);

  return Response.ok(jsonEncode({'message': 'Registered successfully'})); //Placeholder text
}

Future<Response> _loginHandler(Request req) async {
  final Map<String, dynamic> data;
  try
  {
    final bodyString = await req.readAsString();
    data = jsonDecode(bodyString) as Map<String, dynamic>;
  }
  catch (e)
  {
    return Response.badRequest(body: jsonEncode({'error': 'Invalid request body'}));
  }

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
  final name = await _userStore.getName(email);

  return Response.ok(jsonEncode({
    'message': 'Logged in successfully',
    'token': token,
    'name': name,
  }));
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

Future<Response> _adminHandler(Request req) async {
  final authHeader = req.headers['authorization'];

  if (authHeader == null || !authHeader.startsWith('Bearer ')) {
    return Response.unauthorized(jsonEncode({'error': 'Missing or invalid authorization header'}));
  }

  final token = authHeader.substring(7);

  final String email;
  try {
    final jwt = JWT.verify(token, _jwtSecret);
    email = jwt.payload['email'] as String;
  } on JWTExpiredException {
    return Response.unauthorized(jsonEncode({'error': 'Token expired'}));
  } on JWTException catch (_) {
    return Response.unauthorized(jsonEncode({'error': 'Invalid token'}));
  }

  if (!await _userStore.isAdmin(email)) {
    return Response.forbidden(jsonEncode({'error': 'Admins only'}));
  }

  return Response.ok(jsonEncode({'message': 'Welcome, admin'}));
}

Response _echoHandler(Request request) {
  final message = request.params['message'];
  return Response.ok(jsonEncode({'message': '$message\n'}));
}

Middleware _corsHeaders() {
  const headers = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
    'Access-Control-Allow-Headers': 'Origin, Content-Type, Authorization',
  };

  return (Handler innerHandler) {
    return (Request request) async {
      if (request.method == 'OPTIONS') {
        return Response.ok('', headers: headers);
      }

      final response = await innerHandler(request);
      return response.change(headers: headers);
    };
  };
}

void main(List<String> args) async {
  _jwtSecret = SecretKey(Platform.environment['JWT_SECRET'] ?? 'dev-only-fallback-secret-change-me');

  // Card-recognition service started from ml-object-classifier (see README).
  final matcherUrl = cardMatcherUrlFromEnv(Platform.environment);
  _classifyCard = cardMatcherClassifier(matcherUrl);

  // Use any available host or container IP (usually `0.0.0.0`)
  final ip = InternetAddress.anyIPv4;

  // Configure a pipeline that logs requests
  final handler = Pipeline()
      .addMiddleware(logRequests())
      .addMiddleware(_corsHeaders())
      .addHandler(_router.call);

  // Reads PORT from the environment if set, otherwise defaults to 8080
  final port = int.parse(Platform.environment['PORT'] ?? '8080');

  final adminEmails = (Platform.environment['ADMIN_EMAILS'] ?? '')
    .split(',')
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toSet();
    _userStore = InMemoryUserStore(admins: adminEmails);

  final server = await serve(handler, ip, port);
  // server_test.dart's setUp() waits on the first stdout line to know the
  // server is ready to accept requests (await p.stdout.first) — without
  // this print, that future never resolves and the test hangs/times out.
  print('Server listening on port ${server.port}');
  stderr.writeln('Card matcher: $matcherUrl (set CARD_MATCHER_URL to change)');
}
