import 'dart:io';
import 'package:test/test.dart';

import '../bin/config.dart';
import '../bin/db_config.dart';

// Made-up values built at run time, so no secret-looking text is in the repo.
final goodSecret = 'x' * 40;
final dbPassword = 'p' * 12;

/// A minimal valid development environment, plus [extra].
Map<String, String> dev([Map<String, String> extra = const {}]) =>
    {'JWT_SECRET': goodSecret, ...extra};

/// A minimal valid production environment, plus [extra].
Map<String, String> prod([Map<String, String> extra = const {}]) => {
      'APP_ENV': 'production',
      'JWT_SECRET': goodSecret,
      'CORS_ORIGINS': 'https://app.example.com',
      ...extra,
    };

/// Fails with a [ConfigException] whose message names [variable].
Matcher failsNaming(String variable) => throwsA(isA<ConfigException>()
    .having((e) => e.message, 'message', contains(variable)));

void main() {
  test('C1: a full development environment loads with the right types', () {
    final config = ServerConfig.fromMap(dev({
      'PORT': '9000',
      'JWT_EXPIRY_MINUTES': '30',
      'LOG_LEVEL': 'debug',
      'CORS_ORIGINS': 'https://a.example.com, https://b.example.com',
      'CARD_MATCHER_URL': 'http://127.0.0.1:9999',
      'UPLOAD_DIR': '/srv/uploads',
    }));

    expect(config.appEnv, AppEnv.development);
    expect(config.port, 9000);
    expect(config.jwtSecret, goodSecret);
    expect(config.jwtExpiry, const Duration(minutes: 30));
    expect(config.logLevel, LogLevel.debug);
    expect(config.corsOrigins,
        ['https://a.example.com', 'https://b.example.com']);
    expect(config.cardMatcherUrl, Uri.parse('http://127.0.0.1:9999'));
    expect(config.cardMatcherConfigured, isTrue);
    expect(config.uploadDir, '/srv/uploads');
  });

  test('C2: optional settings fall back to safe defaults', () {
    final config = ServerConfig.fromMap(dev());

    expect(config.appEnv, AppEnv.development);
    expect(config.port, 8080);
    expect(config.jwtExpiry, const Duration(minutes: 60));
    expect(config.logLevel, LogLevel.info);
    expect(config.corsOrigins, ['*']);
    expect(config.cardMatcherConfigured, isFalse);
    expect(config.db, isNull);
    expect(config.uploadDir, isNull);
    expect(config.adminEmails, isEmpty);
  });

  test('C4: production without JWT_SECRET stops', () {
    expect(() => ServerConfig.fromMap(prod({'JWT_SECRET': ''})),
        failsNaming('JWT_SECRET'));
    expect(() => ServerConfig.fromMap(prod()..remove('JWT_SECRET')),
        failsNaming('JWT_SECRET'));
  });

  test('C5: production needs a JWT_SECRET of at least 32 characters', () {
    expect(() => ServerConfig.fromMap(prod({'JWT_SECRET': 'x' * 31})),
        failsNaming('JWT_SECRET'));
    expect(ServerConfig.fromMap(prod({'JWT_SECRET': 'x' * 32})).jwtSecret,
        'x' * 32);
  });

  test('C6: development without JWT_SECRET stops and explains .env', () {
    expect(
      () => ServerConfig.fromMap({}),
      throwsA(isA<ConfigException>()
          .having((e) => e.message, 'message', contains('JWT_SECRET'))
          .having((e) => e.message, 'message', contains('.env'))),
    );
  });

  group('C7: invalid values stop and name the variable', () {
    final cases = {
      'PORT': ['abc', '0', '70000'],
      'APP_ENV': ['prod', 'staging'],
      'CARD_MATCHER_URL': ['not a url', 'ftp//missing-colon'],
      'JWT_EXPIRY_MINUTES': ['-5', '0', 'soon'],
      'LOG_LEVEL': ['loud'],
    };
    cases.forEach((variable, values) {
      for (final value in values) {
        test('$variable=$value', () {
          expect(() => ServerConfig.fromMap(dev({variable: value})),
              failsNaming(variable));
        });
      }
    });
  });

  test('C8: production without CORS_ORIGINS stops', () {
    expect(() => ServerConfig.fromMap(prod()..remove('CORS_ORIGINS')),
        failsNaming('CORS_ORIGINS'));
  });

  test('C9: the startup summary masks secrets', () {
    final config = ServerConfig.fromMap(dev({
      'DB_HOST': '127.0.0.1',
      'DB_USER': 'app_api',
      'DB_PASSWORD': dbPassword,
    }));
    final summary = config.summary();

    expect(summary, contains('JWT_SECRET=****'));
    expect(summary, contains('DB_PASSWORD=****'));
    expect(summary, isNot(contains(goodSecret)));
    expect(summary, isNot(contains(dbPassword)));
    expect(summary, contains('PORT=8080'));
  });

  test('C10: error messages never include a secret value', () {
    final shortSecret = 'y' * 20;
    try {
      ServerConfig.fromMap(prod({'JWT_SECRET': shortSecret}));
      fail('expected a ConfigException');
    } on ConfigException catch (e) {
      expect(e.message, isNot(contains(shortSecret)));
    }
    try {
      ServerConfig.fromMap(
          dev({'DB_HOST': '127.0.0.1', 'DB_PASSWORD': dbPassword}));
      fail('expected a ConfigException');
    } on ConfigException catch (e) {
      expect(e.message, isNot(contains(dbPassword)));
    }
  });

  test('C11: database settings behave as before', () {
    expect(ServerConfig.fromMap(dev()).db, isNull);
    expect(
        () => ServerConfig.fromMap(
            dev({'DB_HOST': '127.0.0.1', 'DB_USER': 'app_api'})),
        failsNaming('DB_PASSWORD'));
    final config = ServerConfig.fromMap(dev({
      'DB_HOST': '127.0.0.1',
      'DB_USER': 'app_api',
      'DB_PASSWORD': dbPassword,
    }));
    expect(config.db, isA<DbConfig>());
    expect(config.db!.port, 3306);
  });

    group('C3: environment first, then .env', () {
    late Directory dir;
    late File envFile;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('config_test_');
      envFile = File('${dir.path}/.env');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('a value in .env is used when the environment does not set it', () {
      envFile.writeAsStringSync('JWT_SECRET=$goodSecret\nPORT=9100\n');
      final config = ServerConfig.load({}, envFile);
      expect(config.port, 9100);
      expect(config.jwtSecret, goodSecret);
    });

    test('the environment wins over .env', () {
      envFile.writeAsStringSync('JWT_SECRET=$goodSecret\nPORT=9100\n');
      final config = ServerConfig.load({'PORT': '9200'}, envFile);
      expect(config.port, 9200);
    });

    test('no .env file is fine', () {
      final config = ServerConfig.load(dev(), envFile);
      expect(config.port, 8080);
    });

    test('a bad value in .env still names the variable', () {
      envFile.writeAsStringSync('JWT_SECRET=$goodSecret\nPORT=abc\n');
      expect(() => ServerConfig.load({}, envFile), failsNaming('PORT'));
    });
  });

  test('C13: only config.dart reads Platform.environment', () {
    final readers = Directory('auth_server/bin')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => f.readAsStringSync().contains('Platform.environment'))
        .map((f) => f.uri.pathSegments.last)
        .toList();
    expect(readers, ['config.dart']);
  });

  
  group('C12: .env.example', () {
    final lines = File('.env.example').readAsLinesSync();

    test('lists every setting, each with a comment above it', () {
      for (final name in serverSettings) {
        final at = lines.indexWhere((l) => l.startsWith('$name='));
        expect(at, greaterThan(0), reason: '$name is missing');
        expect(lines[at - 1], startsWith('#'),
            reason: '$name has no comment above it');
      }
    });

    test('leaves every secret empty', () {
      for (final line in lines) {
        final eq = line.indexOf('=');
        if (line.startsWith('#') || eq < 0) continue;
        final name = line.substring(0, eq);
        final value = line.substring(eq + 1);
        if (name.contains('SECRET') || name.contains('PASSWORD')) {
          expect(value, isEmpty, reason: '$name must be left empty');
        }
      }
    });
  });

  test('C14: the old fallback JWT secret is gone from the repo', () async {
    // Built from pieces so this test doesn't find itself.
    final old = ['dev', 'only', 'fallback', 'secret'].join('-');
    final result = await Process.run('git', ['grep', '-l', old]);
    expect(result.stdout, isEmpty);
  });
}