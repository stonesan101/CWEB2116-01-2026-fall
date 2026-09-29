import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:image/image.dart' as img;

/// Standard Pokémon / trading card aspect ratio (63 mm x 88 mm).
const double kCardAspectRatio = 63 / 88;

/// Where the card-shaped capture window sits on screen.
///
/// Used both to draw the overlay and to crop the photo, so the saved image
/// matches exactly what the user lined up inside the frame.
Rect captureFrameRect(Size viewport) {
  final maxWidth = viewport.width * 0.82;
  final maxHeight = viewport.height * 0.62;

  var width = maxWidth;
  var height = width / kCardAspectRatio;
  if (height > maxHeight) {
    height = maxHeight;
    width = height * kCardAspectRatio;
  }

  return Rect.fromCenter(
    center: Offset(viewport.width / 2, viewport.height / 2 - 30),
    width: width,
    height: height,
  );
}

/// Maps the on-screen [frame] to pixel coordinates in the captured photo.
///
/// The live preview fills the screen with a centered "cover" fit, and the
/// photo usually has a higher resolution (and often a different aspect ratio,
/// e.g. 4:3 photo vs 16:9 preview) than the preview stream. The preview shows
/// the centre of what the photo captures, so the mapping is two cover fits:
/// photo -> preview box -> screen. All sizes are in portrait orientation.
Rect frameToImageRect({
  required Rect frame,
  required Size viewport,
  required Size preview,
  required Size image,
}) {
  // Preview box scaled to cover the screen.
  final previewScale = math.max(
    viewport.width / preview.width,
    viewport.height / preview.height,
  );
  final previewOrigin = Offset(
    (viewport.width - preview.width * previewScale) / 2,
    (viewport.height - preview.height * previewScale) / 2,
  );

  // Photo scaled to cover the preview box.
  final imageScale = math.max(
    preview.width / image.width,
    preview.height / image.height,
  );
  final imageOrigin = Offset(
    (preview.width - image.width * imageScale) / 2,
    (preview.height - image.height * imageScale) / 2,
  );

  final scale = previewScale * imageScale;
  final origin = previewOrigin + imageOrigin * previewScale;

  double toImage(double screen, double originAxis, double lower, double upper) =>
      ((screen - originAxis) / scale).clamp(lower, upper).toDouble();

  final left = toImage(frame.left, origin.dx, 0, image.width);
  final top = toImage(frame.top, origin.dy, 0, image.height);
  final right = toImage(frame.right, origin.dx, left, image.width);
  final bottom = toImage(frame.bottom, origin.dy, top, image.height);
  return Rect.fromLTRB(left, top, right, bottom);
}

/// Input for [cropToCaptureFrame]. A plain object so it can be sent to a
/// background isolate with `compute`.
class CropRequest {
  const CropRequest({
    required this.bytes,
    required this.viewport,
    this.displayedPreviewSize,
  });

  /// Encoded photo exactly as returned by the camera.
  final Uint8List bytes;

  /// Size of the camera view on screen when the photo was taken.
  final Size viewport;

  /// Preview size in the orientation it was laid out on screen
  /// (see [displayedPreviewSize]). Null = assume it matches the photo.
  final Size? displayedPreviewSize;
}

/// The preview size in the orientation `CameraPreview` lays it out.
///
/// Camera plugins report [previewSize] in the sensor's landscape orientation;
/// `CameraPreview` shows it landscape only when [landscape] is true (device
/// held sideways - e.g. a desktop browser) and rotated to portrait otherwise.
Size displayedPreviewSize(Size previewSize, {required bool landscape}) =>
    landscape ? previewSize : Size(previewSize.height, previewSize.width);

/// Crops a captured photo to the card frame and re-encodes it as JPEG.
///
/// Applies the EXIF rotation first - many Android phones store the photo
/// sideways with a "rotate" tag. Returns the original bytes if the photo
/// cannot be decoded or the crop would be empty. Top-level so it can run in a
/// background isolate (decoding a full photo on the UI thread causes jank).
Uint8List cropToCaptureFrame(CropRequest request) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(request.bytes);
  } catch (_) {
    // Some format probes throw on data they don't recognise instead of
    // returning null; keep the original photo either way.
  }
  if (decoded == null) return request.bytes;
  final source = img.bakeOrientation(decoded);

  final imageSize = Size(source.width.toDouble(), source.height.toDouble());

  final crop = frameToImageRect(
    frame: captureFrameRect(request.viewport),
    viewport: request.viewport,
    preview: request.displayedPreviewSize ?? imageSize,
    image: imageSize,
  );
  final x = crop.left.round();
  final y = crop.top.round();
  final width = math.min(crop.width.round(), source.width - x);
  final height = math.min(crop.height.round(), source.height - y);
  if (width < 1 || height < 1) return request.bytes;

  final cropped = img.copyCrop(source, x: x, y: y, width: width, height: height);
  return Uint8List.fromList(img.encodeJpg(cropped, quality: 95));
}
