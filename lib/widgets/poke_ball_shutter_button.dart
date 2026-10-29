import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'spinning_poke_ball.dart';

/// The camera's take-photo button: the app's spinning Poké Ball in a white
/// ring with a gold edge.
///
/// Shrinks a little while pressed. While [isBusy] it fades, shows a
/// progress ring and ignores taps. Screen readers announce it as
/// "Take photo".
class PokeBallShutterButton extends StatefulWidget {
  const PokeBallShutterButton({
    super.key,
    required this.onPressed,
    this.isBusy = false,
    this.size = 84,
  });

  /// Called on tap. Null disables the button.
  final VoidCallback? onPressed;

  /// True while a photo is being taken.
  final bool isBusy;

  /// Outer diameter, ring included.
  final double size;

  @override
  State<PokeBallShutterButton> createState() => _PokeBallShutterButtonState();
}

class _PokeBallShutterButtonState extends State<PokeBallShutterButton> {
  bool _pressed = false;

  static const _navy = Color(0xFF003A70);

  bool get _enabled => widget.onPressed != null && !widget.isBusy;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  void didUpdateWidget(PokeBallShutterButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) _pressed = false;
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;

    return Semantics(
      button: true,
      enabled: _enabled,
      label: 'Take photo',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _enabled ? (_) => _setPressed(true) : null,
        onTapUp: _enabled ? (_) => _setPressed(false) : null,
        onTapCancel: () => _setPressed(false),
        onTap: _enabled ? widget.onPressed : null,
        child: AnimatedScale(
          scale: _pressed ? 0.9 : 1,
          duration: const Duration(milliseconds: 100),
          child: Container(
            width: size,
            height: size,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(color: AppColors.yellow, width: 4),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 12,
                  offset: Offset(0, 5),
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedOpacity(
                  opacity: widget.isBusy ? 0.45 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: SpinningPokeBall(
                    size: size - 18,
                    period: const Duration(seconds: 8),
                  ),
                ),
                if (widget.isBusy)
                  SizedBox.expand(
                    child: const CircularProgressIndicator(
                      strokeWidth: 3,
                      color: _navy,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
