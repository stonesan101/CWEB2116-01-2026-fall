import 'db_config.dart';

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

  // Reads and checks every setting from ENV, throws exception
  factory ServerConfig.fromMap(Map<String,String> env)
  {
    throw
    UnimplementedError('ServerConfig.fromMap not implemented yet');
  }

  // One line per setting for the startup log, with secrets masked
  String summary() 
  {
    throw UnimplementedError('ServerConfig.summary');
  }
}