import 'package:flutter_application_1/app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Object Scanner App loads', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(
      ObjectScannerApp(baseUrl: 'http://localhost:8080'),
    );

    // TODO: initialRoute is currently AppRoutes.home (see app.dart's
    // TEMP comment), so this boots into MainShell, not the login
    // screen. Replace this with an assertion that matches real
    // content on your home screen, or temporarily switch
    // initialRoute back to AppRoutes.login to test this flow.
  });
}