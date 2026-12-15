import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart';
import 'package:shelf_router/shelf_router.dart';
import 'dart:convert';
import 'package:flutter_application_1/screens/auth/user_store.dart';
import 'package:bcrypt/bcrypt.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'auth_token.dart';
import 'card_matcher.dart';
import 'db_config.dart';
import 'feedback.dart';
import 'health.dart';
import 'history.dart';
import 'identify.dart';
import 'mysql_user_store.dart';
import 'scan_store.dart';
import 'store_errors.dart';

late final SecretKey _jwtSecret;

/// Sends scans to the card-recognition service (Story #53).
late final ImageClassifier _classifyCard;

/// MySQL when DB_HOST is set (Story #12), otherwise in memory.
late final UserStore _userStore;

/// Stores scans when DB_HOST is set (Story #55), otherwise null.
late final SaveScan? _saveScan;

/// GET /api/health: server, database and card matcher status (Story #54).
late final HealthService _health;

/// Guests can scan without logging in, at most 10 times a minute (Story #48).
final _guestLimiter = GuestRateLimiter();

/// A signed-in user's saved scans (Story #56).
late final Handler _history;

/// "Was this correct?" answers (Story #58).
late final Handler _feedback;

/// The active model's confidence threshold; null without a database.
late final Future<double?> Function()? _threshold;

// Routing
final _router = Router()
  ..get('/api/health', (Request req) => _health.handle(req))
  ..get('/', _rootHandler)
  ..get('/echo/<message>', _echoHandler)
  ..post('/register', _registerHandler)
  ..post('/login', _loginHandler)
  ..get('/me', _meHandler)
  ..get('/admin', _adminHandler)
  ..patch('/api/account', _updateAccountHandler)
  ..delete('/api/account', _deleteAccountHandler)
  ..mount('/api/history', (Request req) => _history(req))
  ..post('/api/feedback', (Request req) => _feedback(req))
  ..post('/api/identify', (Request req) => handleIdentify(req, _jwtSecret,
      classify: _classifyCard,
      saveScan: _saveScan,
      guestLimiter: _guestLimiter,
      confidenceThreshold: _threshold));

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
  final name = (data['name'] as String?)?.trim();
  final password = data['password'] as String?;

  if (password == null || password.isEmpty || email == null || email.isEmpty || name == null || name.isEmpty)
  {
    return Response.badRequest(body: jsonEncode({'error': 'All fields are required'}));
  }

  // Same limits as the users table, so the database never rejects them.
  if (email.trim().length > 255 || name.length > 100)
  {
    return Response.badRequest(body: jsonEncode({'error': 'Email or name is too long'}));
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

/// The email in a valid bearer token, or null.
String? _emailFromToken(Request req) => emailFromToken(req, _jwtSecret);

Future<Map<String, dynamic>?> _jsonBody(Request req) async {
  try {
    final data = jsonDecode(await req.readAsString());
    return data is Map<String, dynamic> ? data : null;
  } on FormatException {
    return null;
  }
}

/// `PATCH /api/account` with `{"name": "..."}`: changes the signed-in user's
/// display name (Story #12, update).
Future<Response> _updateAccountHandler(Request req) async {
  final email = _emailFromToken(req);
  if (email == null) {
    return Response.unauthorized(jsonEncode({'error': 'Invalid or missing token'}));
  }
  final name = (await _jsonBody(req))?['name'];
  if (name is! String || name.trim().isEmpty || name.trim().length > 100) {
    return Response.badRequest(body: jsonEncode({'error': 'Name must be 1 to 100 characters'}));
  }
  if (!await _userStore.updateName(email, name.trim())) {
    return Response.notFound(jsonEncode({'error': 'Account not found'}));
  }
  return Response.ok(jsonEncode({'message': 'Account updated', 'name': name.trim()}));
}

/// `DELETE /api/account` with `{"password": "..."}`: deletes the signed-in
/// user's account (Story #12, delete). The password is checked again so a
/// stolen token alone can't delete an account.
Future<Response> _deleteAccountHandler(Request req) async {
  final email = _emailFromToken(req);
  if (email == null) {
    return Response.unauthorized(jsonEncode({'error': 'Invalid or missing token'}));
  }
  final password = (await _jsonBody(req))?['password'];
  if (password is! String || password.isEmpty) {
    return Response.badRequest(body: jsonEncode({'error': 'Password is required'}));
  }
  final hash = await _userStore.getPasswordHash(email);
  if (hash == null || !BCrypt.checkpw(password, hash)) {
    return Response.unauthorized(jsonEncode({'error': 'Invalid credentials'}));
  }
  await _userStore.delete(email);
  return Response(204);
}

Response _echoHandler(Request request) {
  final message = request.params['message'];
  return Response.ok(jsonEncode({'message': '$message\n'}));
}

Middleware _corsHeaders() {
  const headers = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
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
      .addMiddleware(handleStoreErrors())
      .addHandler(_router.call);

  // Reads PORT from the environment if set, otherwise defaults to 8080
  final port = int.parse(Platform.environment['PORT'] ?? '8080');

  final adminEmails = (Platform.environment['ADMIN_EMAILS'] ?? '')
    .split(',')
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toSet();

  // MySQL when DB_HOST is set, in the environment or auth_server/.env.
  final env = loadEnv(
      Platform.environment, File.fromUri(Platform.script.resolve('../.env')));
  final DbConfig? db;
  // Checked by GET /api/health only when DB_HOST is set (Story #54).
  DependencyCheck? databaseCheck;
  try {
    db = DbConfig.fromEnv(env);
  } on FormatException catch (e) {
    stderr.writeln('Database settings are invalid: ${e.message}');
    exit(1);
  }
  if (db == null) {
    _userStore = InMemoryUserStore(admins: adminEmails);
    _saveScan = null;
    stderr.writeln('Users: in memory (set DB_HOST to use MySQL)');
    _history = historyHandler(_jwtSecret, null, null);
    _feedback = feedbackHandler(_jwtSecret, null);
    _threshold = null;
  } else {
    final UploadDir uploads;
    try {
      uploads = UploadDir.open(env['UPLOAD_DIR']);
    } on FormatException catch (e) {
      stderr.writeln('Scans cannot be saved: ${e.message}');
      exit(1);
    }
    final store = MySqlUserStore(db);
    try {
      await store.ping();
    } on UserStoreUnavailable catch (e) {
      stderr.writeln('Could not connect to MySQL: ${e.reason}');
      exit(1);
    }
    _userStore = store;
    databaseCheck = () async {
      await store.ping();
      return const DependencyResult(CheckState.ok);
    };
    _saveScan = ScanSaver(uploads, MySqlScanStore(db)).save;
    stderr.writeln('Users: MySQL $db');
    _history = historyHandler(_jwtSecret, MySqlHistoryStore(db), uploads);
    _feedback = feedbackHandler(_jwtSecret, MySqlFeedbackStore(db));
    _threshold = activeConfidenceThreshold(db);
  }

  // The card matcher only counts for /api/health when CARD_MATCHER_URL is set;
  // otherwise it's "not_configured" (Story #54).
  final matcherConfigured =
      (Platform.environment['CARD_MATCHER_URL'] ?? '').trim().isNotEmpty;
  _health = HealthService(
    database: databaseCheck,
    cardMatcher: matcherConfigured ? cardMatcherHealthCheck(matcherUrl) : null,
    // e.g. "Health: degraded: card scanning unavailable (card matcher down)"
    log: stderr.writeln,
  );

  final server = await serve(handler, ip, port);
  // server_test.dart's setUp() waits on the first stdout line to know the
  // server is ready to accept requests (await p.stdout.first) — without
  // this print, that future never resolves and the test hangs/times out.
  // ignore: avoid_print
  print('Server listening on port ${server.port}');
  stderr.writeln('Card matcher: $matcherUrl (set CARD_MATCHER_URL to change)');
}
