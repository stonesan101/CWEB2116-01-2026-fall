// Story #69: scan a card from a saved photo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/screens/scan/camera_capture_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

/// A valid 1x1 PNG standing in for a saved card photo (fake data).
final Uint8List photo = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');

/// permission_handler statuses: 0 denied, 1 granted, 4 permanently denied.
void mockCameraPermission(int status) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_permissions, (call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        return status;
      case 'requestPermissions':
        return {1: status}; // 1 = Permission.camera
    }
    return null;
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _RecordingPicker extends ImagePicker {
  ImageSource? source;
  double? maxWidth;
  double? maxHeight;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    this.source = source;
    this.maxWidth = maxWidth;
    this.maxHeight = maxHeight;
    return null;
  }
}

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_permissions, null);
  });

  Future<List<CapturedCard>> pumpPage(
    WidgetTester tester, {
    required PhotoPicker pickPhoto,
  }) async {
    final sent = <CapturedCard>[];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: CameraCapturePage(
        pickPhoto: pickPhoto,
        onSubmit: (card) async => sent.add(card),
      ),
    ));
    await settle(tester);
    return sent;
  }

  testWidgets('P1 the live camera row has a Choose a photo button', (tester) async {
    // The live camera can't start in a widget test, so check the code puts
    // the button beside the shutter and wires it to the picker.
    final source = File('lib/screens/scan/camera_capture_page.dart').readAsStringSync();
    final live = source.split('Widget _buildLiveCamera(')[1].split('Widget _buildPreview(')[0];
    expect(live, contains('PokeBallShutterButton('));
    expect(live, contains('_ChoosePhotoButton('));
  });

  test('P1b/AC5 the default picker uses the gallery, max 1600 px', () async {
    final picker = _RecordingPicker();
    await pickPhotoFromGallery(picker: picker);
    expect(picker.source, ImageSource.gallery);
    expect(picker.maxWidth, 1600);
    expect(picker.maxHeight, 1600);
  });

  testWidgets('P2 permission and camera-error screens offer Choose a photo',
      (tester) async {
    for (final status in [0, 4]) {
      mockCameraPermission(status);
      await pumpPage(tester, pickPhoto: () async => null);
      expect(find.widgetWithText(TextButton, 'Choose a photo'), findsOneWidget,
          reason: 'permission status $status');
    }
    // Camera error: permission granted but no camera plugin in tests.
    mockCameraPermission(1);
    await pumpPage(tester, pickPhoto: () async => null);
    expect(find.text('Camera error'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Choose a photo'), findsOneWidget);
  });

  testWidgets('P3 a picked photo goes to Confirm Scan and Find Card sends its bytes',
      (tester) async {
    mockCameraPermission(0);
    final sent = await pumpPage(tester,
        pickPhoto: () async => XFile.fromData(photo, mimeType: 'image/png'));

    await tester.tap(find.widgetWithText(TextButton, 'Choose a photo'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);

    expect(find.text('Confirm Scan'), findsOneWidget);
    expect(find.text('Retake'), findsOneWidget);
    await tester.tap(find.text('Find Card'));
    await settle(tester);

    expect(sent, hasLength(1));
    expect(sent.single.bytes, photo);
  });

  testWidgets('P4 cancelling the picker stays put and sends nothing', (tester) async {
    mockCameraPermission(0);
    var asked = 0;
    final sent = await pumpPage(tester, pickPhoto: () async {
      asked++;
      return null;
    });

    await tester.tap(find.widgetWithText(TextButton, 'Choose a photo'));
    await settle(tester);

    expect(asked, 1);
    expect(find.text('Camera permission needed'), findsOneWidget);
    expect(find.text('Find Card'), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('P4b an unreadable photo shows a message and sends nothing',
      (tester) async {
    mockCameraPermission(0);
    for (final picker in <PhotoPicker>[
      () async => throw PlatformException(code: 'photo_access_denied'),
      () async => XFile.fromData(Uint8List(0)),
    ]) {
      final sent = await pumpPage(tester, pickPhoto: picker);
      await tester.tap(find.widgetWithText(TextButton, 'Choose a photo'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settle(tester);

      expect(find.text("That photo couldn't be opened. Try another one."), findsOneWidget);
      expect(find.text('Find Card'), findsNothing);
      expect(sent, isEmpty);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('P6 Retake after a picked photo leaves Confirm Scan and deletes the copy',
      (tester) async {
    mockCameraPermission(0);
    final copy = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('pick');
      final file = File('${dir.path}/picked.png');
      await file.writeAsBytes(photo);
      return file;
    });
    await pumpPage(tester, pickPhoto: () async => XFile(copy!.path));

    await tester.tap(find.widgetWithText(TextButton, 'Choose a photo'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(find.text('Confirm Scan'), findsOneWidget);

    await tester.tap(find.text('Retake'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);

    expect(find.text('Confirm Scan'), findsNothing);
    expect(find.text('Camera permission needed'), findsOneWidget,
        reason: 'back to the screen the photo was picked from');
    expect(await tester.runAsync(() => copy!.exists()), isFalse);
  });

  test('P7 the README explains testing with saved photos on the emulator', () {
    final readme = File('README.md').readAsStringSync();
    expect(readme, contains('adb push'));
    expect(readme, contains('/sdcard/Pictures/'));
    expect(readme, contains('Choose a photo'));
  });
}
