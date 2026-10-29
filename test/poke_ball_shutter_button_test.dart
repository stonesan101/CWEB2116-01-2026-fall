import 'package:flutter/material.dart';
import 'package:flutter_application_1/widgets/poke_ball_shutter_button.dart';
import 'package:flutter_application_1/widgets/spinning_poke_ball.dart';
import 'package:flutter_test/flutter_test.dart';

// The Poké Ball spins forever, so these tests use pump() instead of
// pumpAndSettle().

Future<void> pumpShutter(
  WidgetTester tester, {
  required VoidCallback? onPressed,
  bool isBusy = false,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: PokeBallShutterButton(onPressed: onPressed, isBusy: isBusy),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('tapping the Poké Ball takes the photo', (tester) async {
    var taps = 0;
    await pumpShutter(tester, onPressed: () => taps++);

    expect(find.byType(SpinningPokeBall), findsOneWidget);
    await tester.tap(find.byType(PokeBallShutterButton));
    await tester.pump();

    expect(taps, 1);
  });

  testWidgets('is a "Take photo" button for screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpShutter(tester, onPressed: () {});

    expect(
      tester.getSemantics(find.bySemanticsLabel('Take photo')),
      matchesSemantics(
        label: 'Take photo',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('tap target is at least 48 by 48', (tester) async {
    await pumpShutter(tester, onPressed: () {});

    final size = tester.getSize(find.byType(PokeBallShutterButton));
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  testWidgets('ignores taps and shows progress while busy', (tester) async {
    var taps = 0;
    await pumpShutter(tester, onPressed: () => taps++, isBusy: true);

    await tester.tap(find.byType(PokeBallShutterButton));
    await tester.pump();

    expect(taps, 0);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('still works with animations turned off', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: Center(child: PokeBallShutterButton(onPressed: () => taps++)),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(PokeBallShutterButton));
    await tester.pump();

    expect(taps, 1);
  });
}
