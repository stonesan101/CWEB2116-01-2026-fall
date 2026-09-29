import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_application_1/screens/scan/scan_frame.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  const phone = Size(400, 800);

  group('captureFrameRect', () {
    test('has the trading-card aspect ratio and fits the screen', () {
      final frame = captureFrameRect(phone);

      expect(frame.width / frame.height, closeTo(kCardAspectRatio, 1e-9));
      expect(frame.width, lessThanOrEqualTo(phone.width * 0.82 + 1e-9));
      expect(frame.height, lessThanOrEqualTo(phone.height * 0.62 + 1e-9));
      expect(frame.center.dx, phone.width / 2);
    });

    test('is limited by height on short, wide screens', () {
      final frame = captureFrameRect(const Size(800, 400));

      expect(frame.height, closeTo(400 * 0.62, 1e-9));
      expect(frame.width / frame.height, closeTo(kCardAspectRatio, 1e-9));
    });
  });

  group('frameToImageRect', () {
    const frame = Rect.fromLTWH(100, 200, 200, 280);

    test('is the identity when screen, preview and photo match', () {
      final rect = frameToImageRect(
        frame: frame,
        viewport: phone,
        preview: phone,
        image: phone,
      );

      expect(rect, frame);
    });

    test('scales to a higher-resolution photo', () {
      // Photo is 3x the preview resolution, same aspect ratio.
      final rect = frameToImageRect(
        frame: frame,
        viewport: phone,
        preview: phone,
        image: const Size(1200, 2400),
      );

      expect(rect.left, closeTo(300, 1e-6));
      expect(rect.top, closeTo(600, 1e-6));
      expect(rect.width, closeTo(600, 1e-6));
      expect(rect.height, closeTo(840, 1e-6));
    });

    test('accounts for a photo wider than the preview (4:3 vs 16:9)', () {
      // Preview 9:16 exactly fills a 450x800 screen. The 3:4 photo covers
      // more width than the preview, so the preview shows its centre.
      const viewport = Size(450, 800);
      const preview = Size(450, 800);
      const image = Size(3000, 4000);
      final centerFrame = Rect.fromCenter(
        center: const Offset(225, 400),
        width: 90,
        height: 160,
      );

      final rect = frameToImageRect(
        frame: centerFrame,
        viewport: viewport,
        preview: preview,
        image: image,
      );

      // Scale is 4000 / 800 = 5 and the photo is centred.
      expect(rect.center.dx, closeTo(1500, 1e-6));
      expect(rect.center.dy, closeTo(2000, 1e-6));
      expect(rect.width, closeTo(450, 1e-6));
      expect(rect.height, closeTo(800, 1e-6));
    });

    test('clamps the result to the photo bounds', () {
      final rect = frameToImageRect(
        frame: const Rect.fromLTWH(-50, -50, 600, 1000),
        viewport: phone,
        preview: phone,
        image: phone,
      );

      expect(rect, Offset.zero & phone);
    });
  });

  group('cropToCaptureFrame', () {
    Uint8List jpeg(img.Image image) => Uint8List.fromList(img.encodeJpg(image));

    test('crops a photo to the card frame', () {
      final photo = img.Image(width: 400, height: 800);

      final bytes = cropToCaptureFrame(
        CropRequest(bytes: jpeg(photo), viewport: phone),
      );
      final cropped = img.decodeJpg(bytes)!;
      final frame = captureFrameRect(phone);

      expect(cropped.width, closeTo(frame.width, 1));
      expect(cropped.height, closeTo(frame.height, 1));
    });

    test('maps a larger photo using the preview size', () {
      // Camera reports the preview in landscape (800x400), shown rotated to
      // portrait on a phone; the photo is 3x larger.
      final photo = img.Image(width: 1200, height: 2400);

      final bytes = cropToCaptureFrame(
        CropRequest(
          bytes: jpeg(photo),
          viewport: phone,
          displayedPreviewSize: displayedPreviewSize(
            const Size(800, 400),
            landscape: false,
          ),
        ),
      );
      final cropped = img.decodeJpg(bytes)!;
      final frame = captureFrameRect(phone);

      expect(cropped.width, closeTo(frame.width * 3, 2));
      expect(cropped.height, closeTo(frame.height * 3, 2));
    });

    test('keeps a landscape preview unrotated (desktop browser)', () {
      // Webcam 1280x720 shown landscape in a 1280x720 browser window.
      const window = Size(1280, 720);
      final photo = img.Image(width: 1280, height: 720);

      final bytes = cropToCaptureFrame(
        CropRequest(
          bytes: jpeg(photo),
          viewport: window,
          displayedPreviewSize: displayedPreviewSize(
            const Size(1280, 720),
            landscape: true,
          ),
        ),
      );
      final cropped = img.decodeJpg(bytes)!;
      final frame = captureFrameRect(window);

      expect(cropped.width, closeTo(frame.width, 1));
      expect(cropped.height, closeTo(frame.height, 1));
    });

    test('applies the EXIF rotation before cropping', () {
      // Stored sideways (landscape) with "rotate 90" - how many Android
      // phones save portrait photos.
      final sideways = img.Image(width: 800, height: 400);
      sideways.exif.imageIfd.orientation = 6;

      final bytes = cropToCaptureFrame(
        CropRequest(bytes: jpeg(sideways), viewport: phone),
      );
      final cropped = img.decodeJpg(bytes)!;

      // A portrait card crop, not a squashed landscape one.
      expect(cropped.height, greaterThan(cropped.width));
      expect(cropped.width / cropped.height, closeTo(kCardAspectRatio, 0.01));
    });

    test('returns the input unchanged when it is not an image', () {
      final notAnImage = Uint8List.fromList([1, 2, 3, 4]);

      final bytes = cropToCaptureFrame(
        CropRequest(bytes: notAnImage, viewport: phone),
      );

      expect(bytes, notAnImage);
    });
  });
}
