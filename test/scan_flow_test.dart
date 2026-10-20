import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_application_1/app_routes.dart';
import 'package:flutter_application_1/models/scan_result.dart';
import 'package:flutter_application_1/screens/scan/result_screen.dart';
import 'package:flutter_application_1/screens/scan/scan_flow.dart';
import 'package:flutter_application_1/screens/scan/scan_screen.dart';

const _identified = ScanResult(
  objectName: 'Unknown card',
  confidence: 0,
  category: 'Pokémon Card',
  description: 'From the server.',
);

/// Stands in for ScanScreen: closes with [result] when "Identify" is tapped.
Widget _fakeScanner(BuildContext context, Object? result) => Scaffold(
      body: TextButton(
        onPressed: () => Navigator.of(context).pop(result),
        child: const Text('Identify'),
      ),
    );

Widget _app(Object? scannerResult) => MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => startScanFlow(context),
            child: const Text('Start'),
          ),
        ),
      ),
      routes: {
        AppRoutes.scan: (context) => _fakeScanner(context, scannerResult),
        AppRoutes.result: (context) {
          final args = ModalRoute.of(context)!.settings.arguments
              as ResultScreenArgs;
          return Scaffold(body: Text('Result: ${args.result.objectName}'));
        },
      },
    );

void main() {
  testWidgets('an identified card opens the result with the server answer',
      (tester) async {
    await tester.pumpWidget(_app(IdentifiedCard(
      bytes: Uint8List.fromList([1, 2, 3]),
      result: _identified,
    )));

    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Identify'));
    await tester.pumpAndSettle();

    expect(find.text('Result: Unknown card'), findsOneWidget);
    expect(find.textContaining(ScanResult.placeholder.objectName),
        findsNothing);
  });

  testWidgets('closing the scanner without a card returns home',
      (tester) async {
    await tester.pumpWidget(_app(null));

    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Identify'));
    await tester.pumpAndSettle();

    expect(find.text('Start'), findsOneWidget);
    expect(find.textContaining('Result:'), findsNothing);
  });
}
