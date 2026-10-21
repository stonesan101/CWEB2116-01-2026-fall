import 'package:flutter/material.dart';
import 'package:flutter_application_1/screens/auth/auth_service.dart';
import 'package:flutter_application_1/screens/auth/login_screen.dart';
import 'package:flutter_application_1/screens/auth/register_screen.dart';
import 'package:flutter_application_1/theme/app_theme.dart';
import 'package:flutter_application_1/widgets/pokemon_auth_background.dart';
import 'package:flutter_test/flutter_test.dart';

/// Small phone (320x568 dp) with the keyboard open and 200% text, the
/// tightest layout the auth pages need to handle. An overflow fails the test.
Future<void> pumpSmall(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(640, 1136);
  tester.view.devicePixelRatio = 2;
  tester.view.viewInsets = const FakeViewPadding(bottom: 520);
  tester.platformDispatcher.textScaleFactorTestValue = 2.0;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: screen));
}

void main() {
  testWidgets('Login uses the Pokémon background and fits a small screen', (
    WidgetTester tester,
  ) async {
    await pumpSmall(
      tester,
      LoginScreen(
        authService: FakeAuthService(),
        onLoginSuccess: () {},
        onRegisterTap: () {},
      ),
    );

    expect(find.byType(PokemonAuthBackground), findsOneWidget);
    expect(tester.takeException(), isNull);

    // The button can still be reached by scrolling.
    final button = find.widgetWithText(FilledButton, 'Log in');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    expect(find.text('Enter your email'), findsOneWidget);
  });

  testWidgets('Sign Up uses the Pokémon background and fits a small screen', (
    WidgetTester tester,
  ) async {
    await pumpSmall(
      tester,
      RegisterScreen(
        authService: FakeAuthService(),
        onRegisterSuccess: () {},
        onLoginTap: () {},
      ),
    );

    expect(find.byType(PokemonAuthBackground), findsOneWidget);
    expect(tester.takeException(), isNull);

    final button = find.widgetWithText(FilledButton, 'Create account');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    expect(find.text('Enter your name'), findsOneWidget);
  });
}
