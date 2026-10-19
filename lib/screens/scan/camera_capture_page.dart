import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:permission_handler/permission_handler.dart';

/// Standard Pokémon / trading card aspect ratio (63mm x 88mm).
const double kCardAspectRatio = 63 / 88;

/// Dunwoody school colors.
const Color kDunwoodyRed = Color(0xFFC8102E);
const Color kDunwoodyBlack = Color(0xFF000000);

/// The result handed to [CameraCapturePage.onSubmit].
///
/// Carries the raw bytes (works on every platform, including web) plus the
/// underlying [XFile] in case the caller wants the path on mobile.
class CapturedCard {
  const CapturedCard({required this.bytes, required this.file});

  final Uint8List bytes;
  final XFile file;
}

/// A full-bleed card-scanning screen.
///
/// Shows a live camera feed behind a dark scrim with a card-shaped cutout,
/// so the user can line a Pokémon card up inside the frame before capturing.
/// After capture the shot is previewed with Retake / Use This Card.
class CameraCapturePage extends StatefulWidget {
  const CameraCapturePage({super.key, this.onSubmit});

  final Future<void> Function(CapturedCard card)? onSubmit;

  @override
  State<CameraCapturePage> createState() => _CameraCapturePageState();
}

enum _Stage {
  starting,
  permissionDenied,
  permissionPermanentlyDenied,
  cameraError,
  liveCamera,
  previewingImage,
}

class _CameraCapturePageState extends State<CameraCapturePage>
    with WidgetsBindingObserver {
  CameraController? _controller;
  int _cameraInitializationId = 0;

  _Stage _stage = _Stage.starting;
  String? _errorMessage;

  XFile? _capturedFile;
  Uint8List? _capturedBytes;

  bool _isCapturing = false;
  bool _isSubmitting = false;
  bool _isRetaking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startPermissionFlow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cameraInitializationId++;
    final controller = _controller;
    _controller = null;
    controller?.dispose();
    // Security: don't leave the captured card image on disk after teardown.
    _deleteCapturedFile();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _cameraInitializationId++;
      controller.dispose();
      _controller = null;
    } else if (state == AppLifecycleState.resumed &&
        _stage == _Stage.liveCamera) {
      _initializeCamera();
    }
  }

  // ---------------------------------------------------------------------
  // Permission handling
  // ---------------------------------------------------------------------

  Future<void> _startPermissionFlow() async {
    setState(() {
      _stage = _Stage.starting;
      _errorMessage = null;
    });

    // On web there's no permission_handler equivalent — the browser shows
    // its own prompt when the camera is requested, so go straight to init.
    if (kIsWeb) {
      await _initializeCamera();
      return;
    }

    final status = await Permission.camera.status;

    if (status.isGranted) {
      await _initializeCamera();
      return;
    }

    if (status.isPermanentlyDenied) {
      setState(() => _stage = _Stage.permissionPermanentlyDenied);
      return;
    }

    final requested = await Permission.camera.request();

    if (requested.isGranted) {
      await _initializeCamera();
    } else if (requested.isPermanentlyDenied) {
      setState(() => _stage = _Stage.permissionPermanentlyDenied);
    } else {
      setState(() => _stage = _Stage.permissionDenied);
    }
  }

  // ---------------------------------------------------------------------
  // Camera lifecycle
  // ---------------------------------------------------------------------

  Future<void> _initializeCamera() async {
    final initializationId = ++_cameraInitializationId;
    if (!mounted) return;
    setState(() {
      _stage = _Stage.starting;
      _errorMessage = null;
    });

    try {
      final cameras = await availableCameras();

      if (!mounted || initializationId != _cameraInitializationId) return;

      if (cameras.isEmpty) {
        setState(() {
          _stage = _Stage.cameraError;
          _errorMessage = 'No camera was found on this device.';
        });
        return;
      }

      final backCamera = cameras.firstWhere(
            (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await controller.initialize();

      if (!mounted || initializationId != _cameraInitializationId) {
        controller.dispose();
        return;
      }

      setState(() {
        _controller = controller;
        _stage = _Stage.liveCamera;
      });
    } on CameraException catch (e) {
      if (!mounted || initializationId != _cameraInitializationId) return;
      setState(() {
        _stage = _Stage.cameraError;
        _errorMessage = e.description ?? 'Could not access the camera.';
      });
    } catch (_) {
      if (!mounted || initializationId != _cameraInitializationId) return;
      setState(() {
        _stage = _Stage.cameraError;
        _errorMessage = 'Something went wrong starting the camera.';
      });
    }
  }

  // ---------------------------------------------------------------------
  // Capture / retake / submit
  // ---------------------------------------------------------------------

  Future<void> _captureImage({required Size viewportSize}) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _isCapturing) {
      return;
    }

    setState(() => _isCapturing = true);

    XFile? temporaryFile;
    XFile? capturedFile;
    try {
      // Explicit user tap is the only path that fires the shutter.
      final file = await controller.takePicture();
      temporaryFile = file;
      final rawBytes = await file.readAsBytes();
      final bytes = _cropToCaptureFrame(
        rawBytes,
        viewportSize: viewportSize,
        previewSize: controller.value.previewSize,
      );
      capturedFile = kIsWeb
          ? XFile.fromData(bytes, mimeType: 'image/jpeg')
          : await File(file.path)
              .writeAsBytes(bytes)
              .then((_) => XFile(file.path));

      if (!mounted) {
        await _deleteFile(capturedFile);
        return;
      }
      setState(() {
        _capturedFile = capturedFile;
        _capturedBytes = bytes;
        _stage = _Stage.previewingImage;
        _isCapturing = false;
      });
    } on CameraException catch (e) {
      await _deleteFile(capturedFile ?? temporaryFile);
      if (!mounted) return;
      setState(() {
        _isCapturing = false;
        _stage = _Stage.cameraError;
        _errorMessage = e.description ?? 'Failed to capture the image.';
      });
    } catch (_) {
      await _deleteFile(capturedFile ?? temporaryFile);
      if (!mounted) return;
      setState(() {
        _isCapturing = false;
        _stage = _Stage.cameraError;
        _errorMessage = 'Failed to capture the image.';
      });
    }
  }

  Future<void> _retake() async {
    if (_isRetaking) return;
    setState(() => _isRetaking = true);

    try {
      await _deleteCapturedFile();

      final oldController = _controller;
      _controller = null;
      _cameraInitializationId++;
      await oldController?.dispose();

      if (!mounted) return;

      setState(() {
        _capturedFile = null;
        _capturedBytes = null;
        _stage = _Stage.starting;
      });
      await _initializeCamera();
    } finally {
      if (mounted) setState(() => _isRetaking = false);
    }
  }

  Future<void> _submit() async {
    final file = _capturedFile;
    final bytes = _capturedBytes;
    if (file == null || bytes == null || _isSubmitting) return;

    setState(() => _isSubmitting = true);

    try {
      await widget.onSubmit?.call(CapturedCard(bytes: bytes, file: file));
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _deleteCapturedFile() async {
    await _deleteFile(_capturedFile);
  }

  Future<void> _deleteFile(XFile? file) async {
    // On web there's no real filesystem path to clean up.
    if (file == null || kIsWeb) return;
    try {
      final io = File(file.path);
      if (await io.exists()) await io.delete();
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  // ---------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kDunwoodyBlack,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: _buildBody()),
            // Every stage (permission denied, errors, live camera, preview)
            // gets a visible way back, not just the system back gesture.
            if (Navigator.of(context).canPop())
              Positioned(
                top: 8,
                left: 8,
                child: IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).maybePop(),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.close),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    switch (_stage) {
      case _Stage.starting:
        return const Center(
          child: CircularProgressIndicator(color: kDunwoodyRed),
        );

      case _Stage.permissionDenied:
        return _MessageState(
          icon: Icons.no_photography_outlined,
          title: 'Camera permission needed',
          message: 'Camera access is required to scan a card.',
          actionLabel: 'Grant Permission',
          onAction: _startPermissionFlow,
        );

      case _Stage.permissionPermanentlyDenied:
        return _MessageState(
          icon: Icons.settings_outlined,
          title: 'Camera permission blocked',
          message:
          'Camera access was denied. Enable it in your device settings '
              'to scan a card.',
          actionLabel: 'Open Settings',
          onAction: openAppSettings,
        );

      case _Stage.cameraError:
        return _MessageState(
          icon: Icons.error_outline,
          title: 'Camera error',
          message: _errorMessage ?? 'Something went wrong.',
          actionLabel: 'Try Again',
          onAction: _initializeCamera,
        );

      case _Stage.liveCamera:
        return _buildLiveCamera();

      case _Stage.previewingImage:
        return _buildPreview();
    }
  }

  Widget _buildLiveCamera() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(
        child: CircularProgressIndicator(color: kDunwoodyRed),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = constraints.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
        // Full-bleed camera feed, cropped rather than letterboxed.
        FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: controller.value.previewSize?.height ?? 1080,
            height: controller.value.previewSize?.width ?? 1920,
            child: CameraPreview(controller),
          ),
        ),

        // Dark scrim with a card-shaped window punched out of it.
        const _ScanFrameOverlay(),

        // Instruction line sits just under the frame, not at the top.
        const Positioned(
          left: 0,
          right: 0,
          bottom: 150,
          child: Center(
            child: Text(
              'Line the card up inside the frame',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w500,
                shadows: [Shadow(blurRadius: 6, color: Colors.black)],
              ),
            ),
          ),
        ),

            Positioned(
              left: 0,
              right: 0,
              bottom: 40,
              child: Center(
                child: _ShutterButton(
                  isBusy: _isCapturing,
                  onPressed: () => _captureImage(viewportSize: viewportSize),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPreview() {
    final bytes = _capturedBytes;
    if (bytes == null) {
      return const Center(
        child: Text('No image captured.', style: TextStyle(color: Colors.white)),
      );
    }

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              // Image.memory works on web AND mobile; Image.file is
              // unsupported on Flutter Web.
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                width: double.infinity,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isSubmitting || _isRetaking ? null : _retake,
                  icon: const Icon(Icons.replay),
                  label: const Text('Retake'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _isSubmitting ? null : _submit,
                  icon: _isSubmitting
                      ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                      : const Icon(Icons.search),
                  label: const Text('Find Card'),
                  style: FilledButton.styleFrom(
                    backgroundColor: kDunwoodyRed,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Darkens everything outside a centered, card-shaped window and draws
/// red corner brackets around it — the trading-card equivalent of a QR
/// scanner's square reticle.
class _ScanFrameOverlay extends StatelessWidget {
  const _ScanFrameOverlay();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rect = _captureFrameRect(constraints.biggest);

        return CustomPaint(
          size: Size(constraints.maxWidth, constraints.maxHeight),
          painter: _ScanFramePainter(cardRect: rect),
        );
      },
    );
  }
}

Rect _captureFrameRect(Size viewportSize) {
  final maxW = viewportSize.width * 0.82;
  final maxH = viewportSize.height * 0.62;

  double width = maxW;
  double height = width / kCardAspectRatio;
  if (height > maxH) {
    height = maxH;
    width = height * kCardAspectRatio;
  }

  return Rect.fromCenter(
    center: Offset(viewportSize.width / 2, viewportSize.height / 2 - 30),
    width: width,
    height: height,
  );
}

Uint8List _cropToCaptureFrame(
  Uint8List bytes, {
  required Size viewportSize,
  required Size? previewSize,
}) {
  final source = img.decodeImage(bytes);
  if (source == null) return bytes;

  final frame = _captureFrameRect(viewportSize);
  final scale = previewSize == null
      ? math.max(
          viewportSize.width / source.width,
          viewportSize.height / source.height,
        )
      : math.max(
          viewportSize.width / previewSize.height,
          viewportSize.height / previewSize.width,
        );
  final displayedWidth = source.width * scale;
  final displayedHeight = source.height * scale;
  final horizontalOffset = (viewportSize.width - displayedWidth) / 2;
  final verticalOffset = (viewportSize.height - displayedHeight) / 2;
  final left = ((frame.left - horizontalOffset) / scale)
      .round()
      .clamp(0, source.width - 1);
  final top = ((frame.top - verticalOffset) / scale)
      .round()
      .clamp(0, source.height - 1);
  final right = ((frame.right - horizontalOffset) / scale)
      .round()
      .clamp(left + 1, source.width);
  final bottom = ((frame.bottom - verticalOffset) / scale)
      .round()
      .clamp(top + 1, source.height);

  final cropped = img.copyCrop(
    source,
    x: left,
    y: top,
    width: right - left,
    height: bottom - top,
  );
  return Uint8List.fromList(img.encodeJpg(cropped, quality: 95));
}

class _ScanFramePainter extends CustomPainter {
  _ScanFramePainter({required this.cardRect});

  final Rect cardRect;

  static const double _radius = 14;
  static const double _bracketLength = 34;
  static const double _bracketWidth = 5;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      cardRect,
      const Radius.circular(_radius),
    );

    // Scrim everywhere except the card window.
    final scrim = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()..addRRect(rrect),
    );
    canvas.drawPath(scrim, Paint()..color = Colors.black.withOpacity(0.68));

    // Thin outline of the window itself.
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white24,
    );

    // Red corner brackets.
    final bracket = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _bracketWidth
      ..strokeCap = StrokeCap.round
      ..color = kDunwoodyRed;

    final l = cardRect.left;
    final r = cardRect.right;
    final t = cardRect.top;
    final b = cardRect.bottom;

    final path = Path()
    // Top-left
      ..moveTo(l, t + _bracketLength)
      ..lineTo(l, t + _radius)
      ..quadraticBezierTo(l, t, l + _radius, t)
      ..lineTo(l + _bracketLength, t)
    // Top-right
      ..moveTo(r - _bracketLength, t)
      ..lineTo(r - _radius, t)
      ..quadraticBezierTo(r, t, r, t + _radius)
      ..lineTo(r, t + _bracketLength)
    // Bottom-right
      ..moveTo(r, b - _bracketLength)
      ..lineTo(r, b - _radius)
      ..quadraticBezierTo(r, b, r - _radius, b)
      ..lineTo(r - _bracketLength, b)
    // Bottom-left
      ..moveTo(l + _bracketLength, b)
      ..lineTo(l + _radius, b)
      ..quadraticBezierTo(l, b, l, b - _radius)
      ..lineTo(l, b - _bracketLength);

    canvas.drawPath(path, bracket);
  }

  @override
  bool shouldRepaint(_ScanFramePainter oldDelegate) =>
      oldDelegate.cardRect != cardRect;
}

class _ShutterButton extends StatelessWidget {
  const _ShutterButton({required this.isBusy, required this.onPressed});

  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: isBusy ? null : onPressed,
      child: Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
        ),
        padding: const EdgeInsets.all(5),
        child: Container(
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: kDunwoodyRed,
          ),
          child: isBusy
              ? const Padding(
            padding: EdgeInsets.all(18),
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Colors.white,
            ),
          )
              : null,
        ),
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  const _MessageState({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final Future<void> Function() onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: kDunwoodyRed),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 15),
            ),
            const SizedBox(height: 26),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: kDunwoodyRed,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 14,
                ),
              ),
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}