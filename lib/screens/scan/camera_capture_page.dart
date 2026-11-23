import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../services/random_pokemon_api.dart';
import '../../theme/app_theme.dart';
import '../../widgets/poke_ball_shutter_button.dart';
import '../../widgets/pokemon_auth_background.dart';
import '../../widgets/spinning_poke_ball.dart';

/// Picks a saved photo to scan instead of taking one (Story #69), or returns
/// null when the user cancels.
typedef PhotoPicker = Future<XFile?> Function();

/// Longest side of a picked photo, so it stays under the 5 MB upload limit.
const double kPickedPhotoMaxSide = 1600;

/// Opens the system photo picker (gallery, never the camera).
Future<XFile?> pickPhotoFromGallery({ImagePicker? picker}) =>
    (picker ?? ImagePicker()).pickImage(
      source: ImageSource.gallery,
      maxWidth: kPickedPhotoMaxSide,
      maxHeight: kPickedPhotoMaxSide,
      imageQuality: 90,
    );

/// Standard Pokémon / trading card aspect ratio (63mm x 88mm).
const double kCardAspectRatio = 63 / 88;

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
/// Shows the live camera feed through a card-shaped window in the app's
/// Poké Ball background, so the user can line a Pokémon card up inside the
/// gold frame before capturing with the Poké Ball shutter button. After
/// capture the shot is previewed in a gold card frame with Retake / Find
/// Card.
///
/// A random "wild" Pokémon from [wildPokemonLoader] appears above the frame
/// and the top of the background takes its primary type's color. It is
/// loaded once per visit, so the confirm step and retakes keep the same
/// Pokémon. Until it loads, or if it can't, the background stays red.
class CameraCapturePage extends StatefulWidget {
  const CameraCapturePage({
    super.key,
    this.onSubmit,
    this.wildPokemonLoader,
    this.pickPhoto = pickPhotoFromGallery,
  });

  final Future<void> Function(CapturedCard card)? onSubmit;

  /// Used by "Choose a photo"; replaced in tests.
  final PhotoPicker pickPhoto;

  /// Picks the wild Pokémon, e.g. [RandomPokemonApi.fetchRandom]. Null
  /// keeps the default red background.
  final WildPokemonLoader? wildPokemonLoader;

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
  bool _isPicking = false;

  WildPokemon? _wildPokemon;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startPermissionFlow();
    _loadWildPokemon();
  }

  Future<void> _loadWildPokemon() async {
    final loader = widget.wildPokemonLoader;
    if (loader == null) return;
    WildPokemon? pokemon;
    try {
      pokemon = await loader();
    } catch (_) {
      // Purely decorative; keep the red background.
    }
    if (!mounted || pokemon == null) return;
    setState(() => _wildPokemon = pokemon);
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
      // Re-checks permission first, so a photo picked on the permission or
      // camera-error screen goes back to that screen.
      await _startPermissionFlow();
    } finally {
      if (mounted) setState(() => _isRetaking = false);
    }
  }

  /// "Choose a photo": a saved photo goes to the same Confirm Scan step as a
  /// camera shot (Story #69).
  Future<void> _choosePhoto() async {
    if (_isPicking || _isCapturing) return;
    setState(() => _isPicking = true);
    XFile? file;
    try {
      file = await widget.pickPhoto();
      if (file == null) return; // cancelled
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw const FormatException('empty photo');
      if (!mounted) {
        await _deleteFile(file);
        return;
      }
      // The live camera isn't needed while confirming a picked photo.
      final controller = _controller;
      _controller = null;
      _cameraInitializationId++;
      await controller?.dispose();
      if (!mounted) return;
      setState(() {
        _capturedFile = file;
        _capturedBytes = bytes;
        _stage = _Stage.previewingImage;
      });
    } catch (_) {
      await _deleteFile(file);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text("That photo couldn't be opened. Try another one."),
        ));
    } finally {
      if (mounted) setState(() => _isPicking = false);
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

  /// Height of the top row with the close button and the screen title.
  static const double _headerHeight = 64;

  /// Height of the Retake / Find Card row, padding included.
  static const double _previewButtonsHeight = 84;

  /// Where the wild Pokémon banner starts, just under the top bar.
  static const double _bannerTop = 60;

  /// Full height of the wild Pokémon banner.
  static const double _bannerHeight = 90;

  static const Color _navy = Color(0xFF003A70);

  /// The background colors for the current wild Pokémon, red until one
  /// has loaded (or if its type has no color).
  PokemonAuthPalette get _palette {
    final color = _wildPokemon?.color;
    return color == null
        ? PokemonAuthPalette.red
        : PokemonAuthPalette.fromColor(color);
  }

  /// Space the banner takes above the photo on the confirm step.
  double get _previewBannerSpace =>
      _wildPokemon == null ? 0 : _bannerTop + _bannerHeight - _headerHeight;

  @override
  Widget build(BuildContext context) {
    // Fades from red to the type color once the Pokémon arrives.
    return TweenAnimationBuilder<PokemonAuthPalette>(
      tween: _PaletteTween(end: _palette),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeInOut,
      builder: (context, palette, _) => _buildPage(context, palette),
    );
  }

  Widget _buildPage(BuildContext context, PokemonAuthPalette palette) {
    final foreground = palette.foreground;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: foreground == Colors.white
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: PokeBallBackgroundPainter.lowerColor,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final padding = MediaQuery.paddingOf(context);
            // The size the SafeArea below gives the camera, so the window
            // lines up exactly with the area that gets cropped.
            final safeSize = Size(
              constraints.maxWidth - padding.horizontal,
              constraints.maxHeight - padding.vertical,
            );
            final controller = _controller;
            final showFeed = _stage == _Stage.liveCamera &&
                controller != null &&
                controller.value.isInitialized;
            final frame = _captureFrameRect(safeSize)
                .shift(Offset(padding.left, padding.top));
            final bandCenter = switch (_stage) {
              _Stage.liveCamera => frame.center.dy,
              _Stage.previewingImage => padding.top +
                  _headerHeight +
                  _previewBannerSpace +
                  (safeSize.height -
                          _headerHeight -
                          _previewBannerSpace -
                          _previewButtonsHeight) /
                      2,
              _ => padding.top + safeSize.height * 0.42,
            };

            return Stack(
              children: [
                if (showFeed)
                  Positioned.fill(
                    child: SafeArea(child: _buildCameraFeed(controller)),
                  ),
                // Poké Ball background everywhere except the card window.
                Positioned.fill(
                  child: CustomPaint(
                    painter: PokeBallBackgroundPainter(
                      palette: palette,
                      bandCenter: bandCenter,
                      window: showFeed
                          ? RRect.fromRectAndRadius(
                              frame,
                              const Radius.circular(_ScanFramePainter.radius),
                            )
                          : null,
                    ),
                  ),
                ),
                if (showFeed)
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _ScanFramePainter(cardRect: frame),
                    ),
                  ),
                Positioned.fill(
                  child: SafeArea(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: _buildBody(bandCenter - padding.top),
                        ),
                        ..._buildBanner(
                          foreground,
                          frameTop: frame.top - padding.top,
                        ),
                        Positioned(
                          top: 8,
                          left: 8,
                          right: 8,
                          child: _buildTopBar(context, foreground),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The wild Pokémon above the card window or photo, never over the
  /// camera feed or the controls. [frameTop] is the top of the camera
  /// window, measured from the top of the safe area.
  List<Widget> _buildBanner(Color foreground, {required double frameTop}) {
    final pokemon = _wildPokemon;
    if (pokemon == null) return const [];
    final height = switch (_stage) {
      // Shrinks to fit the gap above the window and hides if it's too small.
      _Stage.liveCamera => math.min(_bannerHeight, frameTop - _bannerTop - 6),
      _Stage.starting || _Stage.previewingImage => _bannerHeight,
      _ => 0.0,
    };
    if (height < 36) return const [];
    return [
      Positioned(
        top: _bannerTop,
        left: 16,
        right: 16,
        height: height,
        child: _WildPokemonBanner(pokemon: pokemon, foreground: foreground),
      ),
    ];
  }

  Widget _buildTopBar(BuildContext context, Color foreground) {
    final onLight = foreground != Colors.white;
    return Row(
      children: [
        // Every stage (permission denied, errors, live camera, preview)
        // gets a visible way back, not just the system back gesture.
        if (Navigator.of(context).canPop())
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).maybePop(),
            style: IconButton.styleFrom(
              backgroundColor: onLight ? Colors.black12 : Colors.white24,
              foregroundColor: foreground,
            ),
            icon: const Icon(Icons.close),
          )
        else
          const SizedBox(width: 48),
        Expanded(
          child: Text(
            _stage == _Stage.previewingImage
                ? 'Confirm Scan'
                : 'Scan a Card',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: foreground,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              shadows: onLight
                  ? null
                  : const [
                      Shadow(
                        color: Color(0x66000000),
                        offset: Offset(0, 2),
                        blurRadius: 4,
                      ),
                    ],
            ),
          ),
        ),
        const SizedBox(width: 48),
      ],
    );
  }

  /// [bandCenter] is measured from the top of the safe area.
  Widget _buildBody(double bandCenter) {
    switch (_stage) {
      case _Stage.starting:
        return _buildLoading(bandCenter);

      case _Stage.permissionDenied:
        return _MessageState(
          icon: Icons.no_photography_outlined,
          title: 'Camera permission needed',
          message: 'Camera access is required to scan a card.',
          actionLabel: 'Grant Permission',
          onAction: _startPermissionFlow,
          onChoosePhoto: _choosePhoto,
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
          onChoosePhoto: _choosePhoto,
        );

      case _Stage.cameraError:
        return _MessageState(
          icon: Icons.error_outline,
          title: 'Camera error',
          message: _errorMessage ?? 'Something went wrong.',
          actionLabel: 'Try Again',
          onAction: _initializeCamera,
          onChoosePhoto: _choosePhoto,
        );

      case _Stage.liveCamera:
        return _buildLiveCamera(bandCenter);

      case _Stage.previewingImage:
        return _buildPreview();
    }
  }

  /// The spinning Poké Ball sitting on the band while the camera starts.
  Widget _buildLoading(double bandCenter) {
    const ballSize = 96.0;
    return Stack(
      children: [
        Positioned(
          top: bandCenter - ballSize / 2,
          left: 0,
          right: 0,
          child: const Column(
            children: [
              SpinningPokeBall(
                size: ballSize,
                period: Duration(milliseconds: 1500),
              ),
              SizedBox(height: 16),
              Text(
                'Starting camera…',
                style: TextStyle(
                  color: _navy,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCameraFeed(CameraController controller) {
    // Full-bleed camera feed, cropped rather than letterboxed.
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: controller.value.previewSize?.height ?? 1080,
        height: controller.value.previewSize?.width ?? 1920,
        child: CameraPreview(controller),
      ),
    );
  }

  Widget _buildLiveCamera(double bandCenter) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return _buildLoading(bandCenter);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = constraints.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Instruction line sits just under the frame, not at the top.
            const Positioned(
              left: 16,
              right: 16,
              bottom: 150,
              child: Text(
                'Line the card up inside the frame',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _navy,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),

            Positioned(
              left: 0,
              right: 0,
              bottom: 36,
              child: Center(
                child: PokeBallShutterButton(
                  isBusy: _isCapturing,
                  onPressed: () => _captureImage(viewportSize: viewportSize),
                ),
              ),
            ),

            // Saved photo instead of a camera shot (Story #69).
            Positioned(
              right: 28,
              bottom: 56,
              child: _ChoosePhotoButton(
                isBusy: _isPicking,
                onPressed: _choosePhoto,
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
        child: Text('No image captured.', style: TextStyle(color: _navy)),
      );
    }

    return Column(
      children: [
        SizedBox(height: _headerHeight + _previewBannerSpace),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 8, 28, 8),
            child: Center(
              child: AspectRatio(
                aspectRatio: kCardAspectRatio,
                child: TradingCardFrame(
                  padding: const EdgeInsets.all(4),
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
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isSubmitting || _isRetaking ? null : _retake,
                  icon: const Icon(Icons.replay),
                  label: const Text('Retake'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _navy,
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: _navy, width: 1.5),
                    minimumSize: const Size.fromHeight(52),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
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
                      color: _navy,
                    ),
                  )
                      : const Icon(Icons.search),
                  label: const Text('Find Card'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.yellow,
                    foregroundColor: _navy,
                    disabledBackgroundColor:
                        AppColors.yellow.withValues(alpha: 0.6),
                    disabledForegroundColor: _navy.withValues(alpha: 0.7),
                    minimumSize: const Size.fromHeight(52),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(
                        color: Color(0xFFC7A008),
                        width: 1.5,
                      ),
                    ),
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

/// Gold frame and corner brackets around the card window, like the border
/// of a trading card. The area outside the window is painted by
/// [PokeBallBackgroundPainter].
class _ScanFramePainter extends CustomPainter {
  _ScanFramePainter({required this.cardRect});

  final Rect cardRect;

  static const double radius = 14;
  static const double _bracketLength = 34;
  static const double _bracketWidth = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      cardRect,
      const Radius.circular(radius),
    );

    // Thin gold outline of the window itself.
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = AppColors.yellow,
    );

    // Thicker gold corner brackets with a darker gold edge so they read on
    // both the red top and the light bottom.
    final l = cardRect.left;
    final r = cardRect.right;
    final t = cardRect.top;
    final b = cardRect.bottom;

    final path = Path()
    // Top-left
      ..moveTo(l, t + _bracketLength)
      ..lineTo(l, t + radius)
      ..quadraticBezierTo(l, t, l + radius, t)
      ..lineTo(l + _bracketLength, t)
    // Top-right
      ..moveTo(r - _bracketLength, t)
      ..lineTo(r - radius, t)
      ..quadraticBezierTo(r, t, r, t + radius)
      ..lineTo(r, t + _bracketLength)
    // Bottom-right
      ..moveTo(r, b - _bracketLength)
      ..lineTo(r, b - radius)
      ..quadraticBezierTo(r, b, r - radius, b)
      ..lineTo(r - _bracketLength, b)
    // Bottom-left
      ..moveTo(l + _bracketLength, b)
      ..lineTo(l + radius, b)
      ..quadraticBezierTo(l, b, l, b - radius)
      ..lineTo(l, b - _bracketLength);

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _bracketWidth + 3
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFC7A008),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _bracketWidth
        ..strokeCap = StrokeCap.round
        ..color = AppColors.yellow,
    );
  }

  @override
  bool shouldRepaint(_ScanFramePainter oldDelegate) =>
      oldDelegate.cardRect != cardRect;
}

/// "A wild Charmander appeared!" with the Pokémon's artwork and type, in
/// [foreground] so it reads on the type color behind it. Scales down to
/// whatever height it is given.
class _WildPokemonBanner extends StatelessWidget {
  const _WildPokemonBanner({required this.pokemon, required this.foreground});

  final WildPokemon pokemon;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final type = pokemon.type[0].toUpperCase() + pokemon.type.substring(1);
    return Semantics(
      container: true,
      label: 'A wild ${pokemon.name} appeared! $type type.',
      child: ExcludeSemantics(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PokemonArtwork(id: pokemon.id, size: 90),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'A wild ${pokemon.name} appeared!',
                    style: TextStyle(
                      color: foreground,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: foreground, width: 1.5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 2,
                      ),
                      child: Text(
                        '$type type',
                        style: TextStyle(
                          color: foreground,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lerps both colors of a [PokemonAuthPalette] for the background fade.
class _PaletteTween extends Tween<PokemonAuthPalette> {
  _PaletteTween({super.end});

  @override
  PokemonAuthPalette lerp(double t) {
    final begin = this.begin ?? end!;
    return PokemonAuthPalette(
      top: Color.lerp(begin.top, end!.top, t)!,
      bottom: Color.lerp(begin.bottom, end!.bottom, t)!,
    );
  }
}

/// Round "Choose a photo" button beside the Poké Ball shutter.
class _ChoosePhotoButton extends StatelessWidget {
  const _ChoosePhotoButton({required this.isBusy, required this.onPressed});

  final bool isBusy;
  final VoidCallback onPressed;

  static const Color _navy = Color(0xFF003A70);

  @override
  Widget build(BuildContext context) {
    return IconButton.filled(
      tooltip: 'Choose a photo',
      onPressed: isBusy ? null : onPressed,
      iconSize: 28,
      style: IconButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: _navy,
        minimumSize: const Size(56, 56),
        side: const BorderSide(color: AppColors.yellow, width: 2),
      ),
      icon: const Icon(Icons.photo_library_outlined),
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
    this.onChoosePhoto,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final Future<void> Function() onAction;

  /// Offers a saved photo when the camera can't be used (Story #69).
  final Future<void> Function()? onChoosePhoto;

  static const Color _navy = Color(0xFF003A70);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: TradingCardFrame(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 56, color: AppColors.red),
                const SizedBox(height: 18),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: _navy,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.black54, fontSize: 15),
                ),
                const SizedBox(height: 26),
                FilledButton(
                  onPressed: onAction,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.yellow,
                    foregroundColor: _navy,
                    minimumSize: const Size.fromHeight(52),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(
                        color: Color(0xFFC7A008),
                        width: 1.5,
                      ),
                    ),
                  ),
                  child: Text(actionLabel),
                ),
                if (onChoosePhoto != null) ...[
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: onChoosePhoto,
                    style: TextButton.styleFrom(foregroundColor: _navy),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.photo_library_outlined),
                        SizedBox(width: 8),
                        Text('Choose a photo'),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
