import 'package:flutter/material.dart';

/// The app's Poké Ball image, slowly rotating.
///
/// Used as the watermark on the Home hero card and as the centerpiece of
/// the Login and Sign Up pages. The spin pauses where it is when [animate]
/// is false or the system "remove animations" setting is on.
class SpinningPokeBall extends StatefulWidget {
  const SpinningPokeBall({
    super.key,
    required this.size,
    this.opacity = 1,
    this.animate = true,
    this.period = const Duration(seconds: 30),
  });

  final double size;
  final double opacity;

  /// Set to false to hold the ball still, e.g. when the user turned off
  /// animations in Settings.
  final bool animate;

  /// Time for one full turn.
  final Duration period;

  @override
  State<SpinningPokeBall> createState() => _SpinningPokeBallState();
}

class _SpinningPokeBallState extends State<SpinningPokeBall>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.period,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _applyMotion();
  }

  @override
  void didUpdateWidget(SpinningPokeBall oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.period;
    _applyMotion();
  }

  void _applyMotion() {
    final shouldSpin =
        widget.animate && !MediaQuery.of(context).disableAnimations;
    if (!shouldSpin) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _controller,
      child: Image.asset(
        'assets/images/poke_ball.png',
        width: widget.size,
        height: widget.size,
        opacity: widget.opacity == 1
            ? null
            : AlwaysStoppedAnimation(widget.opacity),
        excludeFromSemantics: true,
      ),
    );
  }
}
