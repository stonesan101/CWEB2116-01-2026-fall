import 'dart:async';

import 'package:mysql_client/exception.dart';
import 'package:mysql_client/mysql_client.dart';

import 'package:flutter_application_1/screens/auth/user_store.dart';
import 'db_config.dart';

/// MySQL error code for a duplicate key (here: an email already registered).
const _duplicateEntry = 1062;

/// Accounts in the `users` table (Story #12), reached as `app_api`.
///
/// Every query is a prepared statement with `?` placeholders, so user input
/// is never part of the SQL. Each call opens a short-lived connection, so a
/// database that restarts is picked up again without restarting the server.
/// Any database problem becomes [UserStoreUnavailable], except a duplicate
/// email, which becomes [DuplicateEmail].
class MySqlUserStore implements UserStore {
  MySqlUserStore(this.config, {this.timeout = const Duration(seconds: 5)});

  final DbConfig config;

  /// Limit for connecting and for each call, so a hung database can't hang
  /// a request.
  final Duration timeout;

  String _normalize(String email) => email.trim().toLowerCase();

  /// Checks the database answers (used on startup).
  Future<void> ping() => _run((conn) => _query(conn, 'SELECT 1', const []));

  @override
  Future<bool> exists(String email) => _run((conn) async {
        final result = await _query(
            conn, 'SELECT 1 FROM users WHERE email = ? LIMIT 1', [_normalize(email)]);
        return result.numOfRows > 0;
      });

  @override
  Future<String?> getPasswordHash(String email) =>
      _column('password_hash', email);

  @override
  Future<void> save(String email, String passwordHash, String name) =>
      _run((conn) => _query(
            conn,
            'INSERT INTO users (email, password_hash, display_name) VALUES (?, ?, ?)',
            [_normalize(email), passwordHash, name],
          ));

  @override
  Future<String?> getName(String email) => _column('display_name', email);

  @override
  Future<bool> isAdmin(String email) async =>
      await _column('role', email) == 'admin';

  @override
  Future<bool> updateName(String email, String name) => _run((conn) async {
        // MySQL reports 0 changed rows when the name is the same, so find the
        // user first rather than relying on the UPDATE's row count.
        final found = await _query(
            conn, 'SELECT id FROM users WHERE email = ? LIMIT 1', [_normalize(email)]);
        if (found.numOfRows == 0) return false;
        await _query(conn, 'UPDATE users SET display_name = ? WHERE id = ?',
            [name, found.rows.first.colByName('id')]);
        return true;
      });

  @override
  Future<bool> delete(String email) => _run((conn) async {
        final result = await _query(
            conn, 'DELETE FROM users WHERE email = ?', [_normalize(email)]);
        return result.affectedRows > BigInt.zero;
      });

  /// One column of the user's row, or null when there is no such user.
  /// [column] is always one of the fixed names above, never user input.
  Future<String?> _column(String column, String email) => _run((conn) async {
        final result = await _query(conn,
            'SELECT $column FROM users WHERE email = ? LIMIT 1', [_normalize(email)]);
        return result.numOfRows == 0 ? null : result.rows.first.colByName(column);
      });

  Future<IResultSet> _query(
      MySQLConnection conn, String sql, List<Object?> params) async {
    final statement = await conn.prepare(sql);
    try {
      return await statement.execute(params);
    } finally {
      await statement.deallocate();
    }
  }

  Future<T> _run<T>(Future<T> Function(MySQLConnection conn) body) async {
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
    } on MySQLServerException catch (e) {
      if (e.errorCode == _duplicateEntry) throw const DuplicateEmail();
      throw UserStoreUnavailable('MySQL error ${e.errorCode} ($config)');
    } catch (e) {
      // Socket errors, timeouts and client errors. The password is never in
      // the reason.
      throw UserStoreUnavailable('${e.runtimeType} ($config)');
    } finally {
      try {
        if (conn != null && conn.connected) await conn.close();
      } catch (_) {
        // Already broken; nothing to close.
      }
    }
  }
}
