import 'dart:async';

import 'package:mysql_client/exception.dart';
import 'package:mysql_client/mysql_client.dart';

import 'db_config.dart';

/// Runs [body] on a short-lived connection, so a database that restarts is
/// picked up again without restarting the server. Every failure is passed to
/// [onError], which returns what to throw instead.
Future<T> withMySql<T>(
  DbConfig config,
  Duration timeout,
  Future<T> Function(MySQLConnection conn) body, {
  required Object Function(Object error) onError,
}) async {
  MySQLConnection? conn;
  try {
    conn = await MySQLConnection.createConnection(
      host: config.host,
      port: config.port,
      userName: config.user,
      password: config.password,
      databaseName: config.database,
      secure: config.secure,
    ).timeout(timeout);
    await conn.connect(timeoutMs: timeout.inMilliseconds);
    return await body(conn).timeout(timeout);
  } catch (e) {
    throw onError(e);
  } finally {
    try {
      if (conn != null && conn.connected) await conn.close();
    } catch (_) {
      // Already broken; nothing to close.
    }
  }
}

/// Runs one prepared statement; [params] fill its `?` placeholders.
Future<IResultSet> preparedQuery(
    MySQLConnection conn, String sql, List<Object?> params) async {
  final statement = await conn.prepare(sql);
  try {
    return await statement.execute(params);
  } finally {
    await statement.deallocate();
  }
}

/// What went wrong, for the server log. Never includes the password.
String mySqlReason(Object error, DbConfig config) =>
    error is MySQLServerException
        ? 'MySQL error ${error.errorCode} ($config)'
        // Socket errors, timeouts and client errors.
        : '${error.runtimeType} ($config)';
