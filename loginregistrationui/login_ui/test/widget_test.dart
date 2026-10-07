import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:login_ui/main.dart';

void main() {
  testWidgets('App launches and shows the login screen', (WidgetTester tester) async {
    await tester.pumpWidget(MyApp());

    // Email and password fields should both be present.
    expect(find.byType(TextFormField), findsNWidgets(2));

    // The "Log in" title and button both exist (two matches is correct here).
    expect(find.text('Log in'), findsNWidgets(2));

    // The link to the register screen should be visible.
    expect(find.text('Create an account'), findsOneWidget);
  });
}