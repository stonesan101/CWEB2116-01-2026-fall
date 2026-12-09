import 'package:mysql_client/mysql_client.dart';

import '../bin/db_config.dart';

/// Only one model version can be active, so the test files that seed one take
/// turns: `dart test` runs files at the same time. Returns the unlock function.
Future<Future<void> Function()> lockSeedTables(DbConfig db) async {
  final conn = await MySQLConnection.createConnection(
    host: db.host,
    port: db.port,
    userName: db.user,
    password: db.password,
    databaseName: db.database,
  );
  await conn.connect();
  final result = await conn.execute("SELECT GET_LOCK('poki_seed_tests', 50)");
  if (result.rows.first.colAt(0) != '1') {
    await conn.close();
    throw StateError('another test run is using the seed tables');
  }
  return conn.close; // closing the connection releases the lock
}
