import 'package:flutter/material.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/models/app_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fakes/fake_health.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('defaults to everything on when nothing is saved', () async {
    SharedPreferences.setMockInitialValues({});

    final preferences = await AppPreferences.load();

    expect(preferences.animations, isTrue);
    expect(preferences.vibration, isTrue);
  });

  test('loads previously saved values', () async {
    SharedPreferences.setMockInitialValues({
      'pref_animations': false,
      'pref_vibration': false,
    });

    final preferences = await AppPreferences.load();

    expect(preferences.animations, isFalse);
    expect(preferences.vibration, isFalse);
  });

  test('changes are saved and survive a restart', () async {
    SharedPreferences.setMockInitialValues({});

    final firstLaunch = await AppPreferences.load();
    firstLaunch.animations = false;
    firstLaunch.vibration = false;
    await Future<void>.delayed(Duration.zero);

    // A fresh load stands in for reopening the app.
    final secondLaunch = await AppPreferences.load();
    expect(secondLaunch.animations, isFalse);
    expect(secondLaunch.vibration, isFalse);
  });

  testWidgets('Settings shows saved values after reopening the app', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({'pref_animations': false});
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final preferences = await AppPreferences.load();
    await tester.pumpWidget(
      ObjectScannerApp(
        baseUrl: 'http://localhost:8080',
        preferences: preferences,
        healthChecker: serverDown,
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final animations = find.widgetWithText(SwitchListTile, 'Animations');
    final vibration = find.widgetWithText(SwitchListTile, 'Vibration');
    expect(tester.widget<SwitchListTile>(animations).value, isFalse);
    expect(tester.widget<SwitchListTile>(vibration).value, isTrue);
  });
}
