import 'dart:io';

import 'card_matcher.dart';
import 'db_config.dart';

/// The process's environment variables merged over auth_server/.env
/// (environment first). The only place the server reads the environment
/// (Story #60).
Map<String, String> processEnv() => loadEnv(
    Platform.environment, File.fromUri(Platform.script.resolve('../.env')));

/// Every variable the server reads. `.env.example` must list each one
/// (checked by config_test.dart).
const serverSettings = [
  'APP_ENV',
  'PORT',
  'JWT_SECRET',
  'JWT_EXPIRY_MINUTES',
  'LOG_LEVEL',
  'CORS_ORIGINS',
  'CARD_MATCHER_URL',
  'DB_HOST',
  'DB_PORT',
  'DB_NAME',
  'DB_USER',
  'DB_PASSWORD',
  'DB_SECURE',
  'UPLOAD_DIR',
  'ADMIN_EMAILS',
];

// server type
enum AppEnv { development, production }

// server log level, most to least verbose
enum LogLevel { debug, info, warning, error }

// Setting is missing or invalid -- [message] names the variable and never includes secret true value
class ConfigException implements Exception {
  const ConfigException(this.message);

  final String message;

  @override
  String toString() => 'ConfigException: $message';
}

// Every server setting, read and checked once at startup
class ServerConfig {
  const ServerConfig({
    required this.appEnv,
    required this.port,
    required this.jwtSecret,
    required this.jwtExpiry,
    required this.logLevel,
    required this.corsOrigins,
    required this.cardMatcherUrl,
    required this.cardMatcherConfigured,
    required this.db,
    required this.uploadDir,
    required this.adminEmails,
  });

  final AppEnv appEnv;
  final int port;
  final String jwtSecret;
  final Duration jwtExpiry;
  final LogLevel logLevel;
  final List<String> corsOrigins;
  final Uri cardMatcherUrl;
  final bool cardMatcherConfigured;
  final DbConfig? db;
  final String? uploadDir;
  final List<String> adminEmails;

  /// Reads the settings from [environment] first, then from [envFile]
  /// (usually auth_server/.env) when it exists, and checks them.
  /// Throws [ConfigException].
  static ServerConfig load(Map<String, String> environment, File envFile) =>
      ServerConfig.fromMap(loadEnv(environment, envFile));

  // Reads and checks every setting from ENV, throws exception
  factory ServerConfig.fromMap(Map<String, String> env) {
    // A trimmed value, or null when the variable is missing or empty.
    String? read(String key) {
      final value = env[key]?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    // A whole number in [min, max], or [fallback] when the variable is unset.
    int readInt(String key, int fallback, int min, int max) {
      final text = read(key);
      if (text == null) return fallback;
      final value = int.tryParse(text);
      if (value == null || value < min || value > max) {
        throw ConfigException('$key must be a whole number from $min to $max');
      }
      return value;
    }

    // APP_ENV
    final AppEnv appEnv;
    switch (read('APP_ENV') ?? 'development') {
      case 'development':
        appEnv = AppEnv.development;
      case 'production':
        appEnv = AppEnv.production;
      default:
        throw const ConfigException(
            'APP_ENV must be development or production');
    }
    final production = appEnv == AppEnv.production;

    // JWT_SECRET (no built-in fallback; the value is never put in a message)
    final jwtSecret = read('JWT_SECRET');
    if (jwtSecret == null) {
      throw ConfigException(production
          ? 'JWT_SECRET is required in production'
          : 'JWT_SECRET is not set. Add a line like '
              'JWT_SECRET=<at least 32 random characters> to auth_server/.env '
              '(see .env.example)');
    }
    if (production && jwtSecret.length < 32) {
      throw const ConfigException(
          'JWT_SECRET must be at least 32 characters in production');
    }

    // PORT and JWT_EXPIRY_MINUTES
    final port = readInt('PORT', 8080, 1, 65535);
    final expiryMinutes = readInt('JWT_EXPIRY_MINUTES', 60, 1, 7 * 24 * 60);

    // LOG_LEVEL
    final levelText = read('LOG_LEVEL') ?? 'info';
    final logLevel = LogLevel.values.where((l) => l.name == levelText);
    if (logLevel.isEmpty) {
      throw ConfigException('LOG_LEVEL must be one of '
          '${LogLevel.values.map((l) => l.name).join(', ')}');
    }

    // CORS_ORIGINS (comma-separated; required in production)
    final corsText = read('CORS_ORIGINS');
    if (corsText == null && production) {
      throw const ConfigException('CORS_ORIGINS is required in production');
    }
    final corsOrigins = corsText == null
        ? const ['*']
        : corsText
            .split(',')
            .map((o) => o.trim())
            .where((o) => o.isNotEmpty)
            .toList();

    // CARD_MATCHER_URL (reuses the check from card_matcher.dart)
    final Uri cardMatcherUrl;
    try {
      cardMatcherUrl = cardMatcherUrlFromEnv(env);
    } on FormatException catch (e) {
      throw ConfigException(e.message);
    }

    // DB_* (reuses DbConfig; its messages name the variable, never the password)
    final DbConfig? db;
    try {
      db = DbConfig.fromEnv(env);
    } on FormatException catch (e) {
      throw ConfigException(e.message);
    }

    // ADMIN_EMAILS (development helper until the role story removes it)
    final adminEmails = (read('ADMIN_EMAILS') ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    return ServerConfig(
      appEnv: appEnv,
      port: port,
      jwtSecret: jwtSecret,
      jwtExpiry: Duration(minutes: expiryMinutes),
      logLevel: logLevel.first,
      corsOrigins: corsOrigins,
      cardMatcherUrl: cardMatcherUrl,
      cardMatcherConfigured: read('CARD_MATCHER_URL') != null,
      db: db,
      uploadDir: read('UPLOAD_DIR'),
      adminEmails: adminEmails,
    );
  }

  // One line per setting for the startup log, with secrets masked
  String summary() {
    const notSet = '(not set)';
    final lines = <String>[
      'APP_ENV=${appEnv.name}',
      'PORT=$port',
      'JWT_SECRET=****',
      'JWT_EXPIRY_MINUTES=${jwtExpiry.inMinutes}',
      'LOG_LEVEL=${logLevel.name}',
      'CORS_ORIGINS=${corsOrigins.join(',')}',
      'CARD_MATCHER_URL=$cardMatcherUrl'
          '${cardMatcherConfigured ? '' : ' (default)'}',
      if (db == null)
        'DB_HOST=$notSet (users in memory)'
      else ...[
        'DB_HOST=${db!.host}',
        'DB_PORT=${db!.port}',
        'DB_NAME=${db!.database}',
        'DB_USER=${db!.user}',
        'DB_PASSWORD=****',
        'DB_SECURE=${db!.secure}',
      ],
      'UPLOAD_DIR=${uploadDir ?? notSet}',
      'ADMIN_EMAILS=${adminEmails.isEmpty ? notSet : adminEmails.length}',
    ];
    return lines.join('\n');
  }
}