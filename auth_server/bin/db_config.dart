import 'dart:io';

/// MySQL connection settings for the API (Story #12).
///
/// Read from environment variables, or from a git-ignored `.env` file
/// (environment variables win). Without `DB_HOST` the server keeps the
/// in-memory user store, so it still runs and tests without MySQL.
class DbConfig {
  const DbConfig({
    required this.host,
    required this.port,
    required this.database,
    required this.user,
    required this.password,
    this.secure = true,
  });

  final String host;
  final int port;
  final String database;
  final String user;
  final String password;

  /// Use TLS. MySQL 8 needs it (or RSA) for its default login method.
  final bool secure;

  /// Null when `DB_HOST` isn't set. Throws [FormatException] on a bad
  /// setting; the message never includes the password.
  static DbConfig? fromEnv(Map<String, String> env) {
    String? read(String key) {
      final value = env[key]?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    final host = read('DB_HOST');
    if (host == null) return null;

    final portText = read('DB_PORT') ?? '3306';
    final port = int.tryParse(portText);
    if (port == null || port < 1 || port > 65535) {
      throw FormatException('DB_PORT must be a port number', portText);
    }
    final user = read('DB_USER');
    final password = env['DB_PASSWORD'];
    if (user == null) throw const FormatException('DB_USER is not set');
    if (password == null || password.isEmpty) {
      throw const FormatException('DB_PASSWORD is not set');
    }
    final secureText = (read('DB_SECURE') ?? 'true').toLowerCase();
    if (secureText != 'true' && secureText != 'false') {
      throw FormatException('DB_SECURE must be true or false', secureText);
    }

    return DbConfig(
      host: host,
      port: port,
      database: read('DB_NAME') ?? 'app_db',
      user: user,
      password: password,
      secure: secureText == 'true',
    );
  }

  /// For logs: never includes the password.
  @override
  String toString() => '$user@$host:$port/$database';
}

/// Environment variables merged over a `.env` file, when it exists.
Map<String, String> loadEnv(Map<String, String> environment, File envFile) {
  if (!envFile.existsSync()) return environment;
  return {...parseDotEnv(envFile.readAsStringSync()), ...environment};
}

/// Parses `KEY=value` lines. Blank lines and `#` comments are skipped, and
/// matching single or double quotes around a value are removed.
Map<String, String> parseDotEnv(String text) {
  final values = <String, String>{};
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final key = line.substring(0, eq).trim();
    var value = line.substring(eq + 1).trim();
    if (value.length >= 2 &&
        (value.startsWith('"') && value.endsWith('"') ||
            value.startsWith("'") && value.endsWith("'"))) {
      value = value.substring(1, value.length - 1);
    }
    values[key] = value;
  }
  return values;
}
