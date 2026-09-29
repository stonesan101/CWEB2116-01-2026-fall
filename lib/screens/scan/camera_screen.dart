// Card scanning camera. Based on Eric Stone's camera capture page from the
// 8-build-camera-and-scan-ui branch, integrated into the app and restyled.

import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'scan_frame.dart';

// App palette (matches the Home screen).
const Color _background = Color(0xFF10182F);
const Color _navy = Color(0xFF1D2C5E);
const Color _yellow = Color(0xFFFFCB05);
const Color _red = Color(0xFFE3350D);

/// A card photo taken by [CameraScreen], cropped to the scan frame.
///
/// Only the JPEG bytes are kept - the camera's temporary file is deleted as
/// soon as it has been read, so no card photos are left on the device.
class CapturedCard {
  const CapturedCard({required this.bytes});

  final Uint8List bytes;
}

/// Full-screen card scanner.
///
/// Shows the live camera behind a dark scrim with a card-shaped window so the
/// user can line a card up, then previews the shot with Retake / Use This Card.
/// By default the screen closes and returns the [CapturedCard] to the caller
/// (`Navigator.pop`); pass [onSubmit] to handle it differently.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key, this.onSubmit});

  final void Function(CapturedCard card)? onSubmit;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

enum _Stage {
  starting,
  noCamera,
  permissionDenied,
  permissionPermanentlyDenied,
  cameraError,
  liveCamera,
  previewingImage,
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  // The device has one camera to share. A new controller must not start until
  // earlier ones - possibly from a camera screen that was just closed - have
  // shut down, or their late dispose() can turn off the new camera.
  static Future<void> _pendingDisposal = Future<void>.value();

  // Camera screens currently open. A closing screen's dispose() runs after the
  // next one may already have opened, so only the last one restores rotation.
  static int _openScreens = 0;

  CameraController? _controller;
  // A controller that is still starting up, so a release can shut it down too.
  CameraController? _initializingController;
  // Bumped whenever a camera start is superseded, so late results are ignored.
  int _cameraInitializationId = 0;

  _Stage _stage = _Stage.starting;
  String? _errorMessage;
  Uint8List? _capturedBytes;
  bool _isCapturing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The preview, card frame and crop are laid out for portrait only.
    _openScreens++;
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _startPermissionFlow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _releaseCamera();
    if (--_openScreens == 0) {
      // Empty list = back to the orientations the app allows everywhere else.
      SystemChrome.setPreferredOrientations(const []);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
        // Free the camera while the app is in the background - but not in the
        // middle of taking a photo; _captureImage releases it when it's done.
        if (_controller != null && !_isCapturing) {
          _releaseCamera();
          if (mounted) setState(() {});
        }
      case AppLifecycleState.resumed:
        if (_stage == _Stage.liveCamera && _controller == null) {
          _initializeCamera();
        } else if (_stage == _Stage.permissionDenied ||
            _stage == _Stage.permissionPermanentlyDenied) {
          // The user may have allowed the camera in system Settings.
          _recheckPermission();
        }
      default:
        break;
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

    // Browsers show their own camera prompt when the camera is opened; a
    // refusal comes back as a CameraException (handled in _initializeCamera).
    if (kIsWeb) {
      await _initializeCamera();
      return;
    }

    // Listing cameras needs no permission, so don't ask for access on a
    // device that has nothing to grant it to.
    try {
      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() => _stage = _Stage.noCamera);
        return;
      }
    } catch (e) {
      // Let _initializeCamera report camera problems after the permission step.
      debugPrint('CameraScreen: availableCameras failed: $e');
    }

    // request() returns straight away if access was already granted. On
    // Android only the request result can tell "permanently denied" apart
    // (see the permission_handler README), so don't pre-check the status.
    final status = await Permission.camera.request();
    if (!mounted) return;

    if (status.isGranted || status.isLimited) {
      await _initializeCamera();
    } else if (status.isRestricted) {
      // Blocked by parental controls or a device policy - Settings won't help.
      _showError('Camera access is restricted on this device, for example by '
          'parental controls or a device policy.');
    } else if (status.isPermanentlyDenied) {
      setState(() => _stage = _Stage.permissionPermanentlyDenied);
    } else {
      setState(() => _stage = _Stage.permissionDenied);
    }
  }

  /// Status check only - never shows a dialog, so resuming can't loop prompts.
  Future<void> _recheckPermission() async {
    if (kIsWeb) return;
    final status = await Permission.camera.status;
    if (!mounted) return;
    if (status.isGranted &&
        (_stage == _Stage.permissionDenied ||
            _stage == _Stage.permissionPermanentlyDenied)) {
      await _initializeCamera();
    }
  }

  // ---------------------------------------------------------------------
  // Camera lifecycle
  // ---------------------------------------------------------------------

  Future<void> _initializeCamera() async {
    // Never keep two controllers alive (e.g. "Try Again" after a failure).
    _releaseCamera();
    final initializationId = ++_cameraInitializationId;
    if (!mounted) return;
    setState(() {
      _stage = _Stage.starting;
      _errorMessage = null;
    });

    try {
      await _pendingDisposal;
      final cameras = await availableCameras();
      if (!mounted || initializationId != _cameraInitializationId) return;

      if (cameras.isEmpty) {
        setState(() => _stage = _Stage.noCamera);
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
      _initializingController = controller;

      try {
        await controller.initialize();
      } catch (_) {
        if (identical(_initializingController, controller)) {
          _initializingController = null;
          _queueDisposal(controller);
        }
        rethrow;
      }
      // Released while starting (screen closed, app paused): _releaseCamera
      // has already queued this controller's disposal.
      if (!identical(_initializingController, controller)) return;
      _initializingController = null;
      if (!mounted || initializationId != _cameraInitializationId) {
        _queueDisposal(controller);
        return;
      }

      if (!kIsWeb) {
        // Keep photos portrait even if the phone is held sideways (iOS follows
        // the physical orientation otherwise), matching the portrait crop.
        try {
          await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
        } catch (e) {
          debugPrint('CameraScreen: lockCaptureOrientation failed: $e');
        }
        if (!mounted || initializationId != _cameraInitializationId) {
          _queueDisposal(controller);
          return;
        }
      }

      setState(() {
        _controller = controller;
        _stage = _Stage.liveCamera;
      });
    } catch (e) {
      // Details go to the debug log; users get a plain message.
      debugPrint('CameraScreen: camera start failed: $e');
      if (!mounted || initializationId != _cameraInitializationId) return;

      // Permission refusals reported by the camera plugin itself (e.g. the
      // browser prompt on web, or access revoked while the app was open).
      final code = e is CameraException ? e.code : null;
      if (code == 'CameraAccessDenied' ||
          code == 'CameraAccessDeniedWithoutPrompt') {
        // On phones only Settings can undo a refusal at this point.
        setState(() => _stage = kIsWeb
            ? _Stage.permissionDenied
            : _Stage.permissionPermanentlyDenied);
      } else if (code == 'CameraAccessRestricted') {
        _showError('Camera access is restricted on this device, for example '
            'by parental controls or a device policy.');
      } else {
        _showError(
          'The camera could not be started. It may be in use by another app.',
        );
      }
    }
  }

  void _releaseCamera() {
    _cameraInitializationId++;
    final controller = _controller;
    _controller = null;
    if (controller != null) _queueDisposal(controller);
    // CameraController.dispose() waits for a pending initialize() itself.
    final starting = _initializingController;
    _initializingController = null;
    if (starting != null) _queueDisposal(starting);
  }

  /// Disposes [controller] after any earlier disposals; see [_pendingDisposal].
  static void _queueDisposal(CameraController controller) {
    _pendingDisposal = _pendingDisposal.then((_) async {
      try {
        await controller.dispose();
      } catch (e) {
        debugPrint('CameraScreen: camera dispose failed: $e');
      }
    });
  }

  void _showError(String message) {
    setState(() {
      _stage = _Stage.cameraError;
      _errorMessage = message;
    });
  }

  // ---------------------------------------------------------------------
  // Capture / retake / submit
  // ---------------------------------------------------------------------

  Future<void> _captureImage(Size viewport) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _isCapturing) {
      return;
    }
    setState(() => _isCapturing = true);

    try {
      // Only an explicit tap on the shutter takes a photo.
      final file = await controller.takePicture();
      final rawBytes = await file.readAsBytes();
      await _deleteTemporaryFile(file);

      final bytes = await compute(
        cropToCaptureFrame,
        CropRequest(
          bytes: rawBytes,
          viewport: viewport,
          displayedPreviewSize: controller.value.previewSize == null
              ? null
              : _previewLayoutSize(controller.value),
        ),
      );
      if (!mounted) return;

      // Release the camera while the user reviews the shot.
      _releaseCamera();
      setState(() {
        _capturedBytes = bytes;
        _stage = _Stage.previewingImage;
        _isCapturing = false;
      });
    } catch (e) {
      debugPrint('CameraScreen: capture failed: $e');
      if (!mounted) return;
      // Don't leave the camera running behind the error card.
      _releaseCamera();
      _isCapturing = false;
      _showError('The photo could not be taken. Please try again.');
    }
  }

  Future<void> _retake() async {
    setState(() => _capturedBytes = null);
    await _initializeCamera();
  }

  void _submit() {
    final bytes = _capturedBytes;
    if (bytes == null) return;
    final card = CapturedCard(bytes: bytes);

    final onSubmit = widget.onSubmit;
    if (onSubmit != null) {
      // Scan-session mode: hand the card over and go straight back to the
      // live camera for the next one.
      onSubmit(card);
      _retake();
    } else {
      Navigator.of(context).pop(card);
    }
  }

  Future<void> _deleteTemporaryFile(XFile file) async {
    // On web the photo is an in-memory blob, not a file.
    if (kIsWeb) return;
    try {
      final tempFile = File(file.path);
      if (await tempFile.exists()) await tempFile.delete();
    } catch (_) {
      // Best effort - the OS clears the app's cache directory eventually.
    }
  }

  // ---------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Release the camera as soon as the screen starts closing, not when the
      // exit animation ends - the user can reopen the scanner before that.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && (_controller != null || _initializingController != null)) {
          setState(_releaseCamera);
        }
      },
      child: Scaffold(
        backgroundColor: _background,
        body: SafeArea(child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    switch (_stage) {
      case _Stage.starting:
        return _withCloseButton(
          const Center(child: CircularProgressIndicator(color: _yellow)),
        );

      case _Stage.noCamera:
        return _MessageState(
          icon: Icons.no_photography_outlined,
          title: 'No camera found',
          message: 'This device has no camera, so cards cannot be scanned here.',
          actionLabel: 'Go Back',
          onAction: () => Navigator.of(context).maybePop(),
        );

      case _Stage.permissionDenied:
        return _withCloseButton(
          _MessageState(
            icon: Icons.no_photography_outlined,
            title: 'Camera permission needed',
            message: 'Camera access is required to scan a card.',
            actionLabel: 'Allow Camera',
            onAction: _startPermissionFlow,
          ),
        );

      case _Stage.permissionPermanentlyDenied:
        return _withCloseButton(
          _MessageState(
            icon: Icons.settings_outlined,
            title: 'Camera permission blocked',
            message: 'Camera access was denied. Enable it in your device '
                'settings to scan a card.',
            actionLabel: 'Open Settings',
            onAction: openAppSettings,
          ),
        );

      case _Stage.cameraError:
        return _withCloseButton(
          _MessageState(
            icon: Icons.error_outline,
            title: 'Camera error',
            message: _errorMessage ?? 'Something went wrong.',
            actionLabel: 'Try Again',
            onAction: _initializeCamera,
          ),
        );

      case _Stage.liveCamera:
        return _withCloseButton(_buildLiveCamera());

      case _Stage.previewingImage:
        return _buildPreview();
    }
  }

  Widget _withCloseButton(Widget child) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          top: 8,
          left: 8,
          child: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close, color: Colors.white, size: 28),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveCamera() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(child: CircularProgressIndicator(color: _yellow));
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        final previewLayout = _previewLayoutSize(controller.value);
        return Stack(
          fit: StackFit.expand,
          children: [
            // Full-screen camera feed, cropped rather than letterboxed (and
            // clipped, so the overflow can't paint under the status bar). The
            // box has the same shape CameraPreview uses, and cropToCaptureFrame
            // is given the same size, so the crop matches what is on screen.
            FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: previewLayout.width,
                height: previewLayout.height,
                child: CameraPreview(controller),
              ),
            ),
            const _ScanFrameOverlay(),
            Positioned(
              left: 24,
              right: 24,
              top: _instructionTop(viewport),
              child: const Text(
                'Line the card up inside the frame',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  shadows: [Shadow(blurRadius: 6, color: Colors.black)],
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
                  onPressed: () => _captureImage(viewport),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Preview size in the orientation CameraPreview lays it out - the same
  /// orientation rule CameraPreview itself uses.
  static Size _previewLayoutSize(CameraValue value) {
    final orientation = value.previewPauseOrientation ??
        value.lockedCaptureOrientation ??
        value.deviceOrientation;
    return displayedPreviewSize(
      value.previewSize ?? const Size(1920, 1080),
      landscape: orientation == DeviceOrientation.landscapeLeft ||
          orientation == DeviceOrientation.landscapeRight,
    );
  }

  /// Puts the instruction just below the card frame, or above it on short
  /// screens where it would otherwise overlap the card or the shutter.
  static double _instructionTop(Size viewport) {
    const textHeight = 22.0;
    const gap = 12.0;
    const shutterTop = 40 + 76 + gap; // shutter bottom offset + size + gap
    final frame = captureFrameRect(viewport);
    final below = frame.bottom + gap;
    if (below + textHeight <= viewport.height - shutterTop) return below;
    return (frame.top - gap - textHeight).clamp(0.0, viewport.height).toDouble();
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
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 0),
          child: Text(
            'Is the whole card clear and in focus?',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              // Image.memory works on mobile and web (Image.file does not on web).
              child: Image.memory(bytes, fit: BoxFit.contain),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _retake,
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
                  onPressed: _submit,
                  icon: const Icon(Icons.check),
                  label: const Text('Use This Card'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _yellow,
                    foregroundColor: _navy,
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

/// Darkens everything outside the card-shaped window and draws corner
/// brackets around it - the card equivalent of a QR scanner's reticle.
class _ScanFrameOverlay extends StatelessWidget {
  const _ScanFrameOverlay();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return CustomPaint(
          size: constraints.biggest,
          painter: _ScanFramePainter(
            cardRect: captureFrameRect(constraints.biggest),
          ),
        );
      },
    );
  }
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
    canvas.drawPath(
      scrim,
      Paint()..color = _background.withValues(alpha: 0.7),
    );

    // Thin outline of the window itself.
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white24,
    );

    // Corner brackets.
    final bracket = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _bracketWidth
      ..strokeCap = StrokeCap.round
      ..color = _yellow;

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
    return Semantics(
      button: true,
      label: 'Take photo',
      child: GestureDetector(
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
              color: _red,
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
            Icon(icon, size: 56, color: _yellow),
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
                backgroundColor: _yellow,
                foregroundColor: _navy,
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
