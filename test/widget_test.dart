import 'package:flutter_application_1/app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Object Scanner App loads', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const ObjectScannerApp());

    expect(find.text('Login'), findsOneWidget);
  });
}
