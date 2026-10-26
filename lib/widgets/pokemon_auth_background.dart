import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'spinning_poke_ball.dart';

/// Color set for the top half of [PokemonAuthBackground].
///
/// Login uses [red] and Sign Up uses [blue] so the two pages feel related
/// but are easy to tell apart.
class PokemonAuthPalette {
  const PokemonAuthPalette({required this.top, required this.bottom});

  final Color top;
  final Color bottom;

  static const red = PokemonAuthPalette(
    top: AppColors.red,
    bottom: Color(0xFF9E1B0A),
  );

  static const blue = PokemonAuthPalette(
    top: Color(0xFF3D7DCA),
    bottom: Color(0xFF003A70),
  );

  /// A palette for any color, e.g. a Pokémon type color. The gradient only
  /// darkens a little so light colors stay light enough for dark text.
  factory PokemonAuthPalette.fromColor(Color color) => PokemonAuthPalette(
        top: color,
        bottom: Color.lerp(color, Colors.black, 0.2)!,
      );

  /// Dark text color used on light palettes.
  static const darkForeground = Color(0xFF1B1B1F);

  /// White or [darkForeground], whichever stays more readable across the
  /// whole gradient (the worst of its contrast against [top] and [bottom]).
  Color get foreground {
    double worstContrast(Color text) => math.min(
          contrastRatio(text, top),
          contrastRatio(text, bottom),
        );
    return worstContrast(Colors.white) >= worstContrast(darkForeground)
        ? Colors.white
        : darkForeground;
  }

  /// WCAG contrast ratio between two colors, from 1 to 21.
  static double contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  @override
  bool operator ==(Object other) =>
      other is PokemonAuthPalette && other.top == top && other.bottom == bottom;

  @override
  int get hashCode => Object.hash(top, bottom);
}

/// Poké Ball styled page for the auth screens, drawn entirely in code.
///
/// The top is a colored gradient with a faint Poké Ball watermark, then the
/// black band with the app's spinning Poké Ball (the same one as on Home)
/// in the middle, then a light lower half that holds [child] inside a
/// trading card style panel. Everything scrolls together
/// so the form stays reachable with the keyboard open.
class PokemonAuthBackground extends StatelessWidget {
  const PokemonAuthBackground({
    super.key,
    required this.palette,
    required this.subtitle,
    required this.child,
    this.pokemonId,
  });

  final PokemonAuthPalette palette;

  /// Short line under the app name, e.g. "Welcome back, Trainer!".
  final String subtitle;

  /// The form shown inside the card.
  final Widget child;

  /// National Pokédex number of the Pokémon standing on the band, loaded
  /// from PokéAPI's official artwork. Nothing is shown when null or offline.
  final int? pokemonId;

  static const lowerColor = PokeBallBackgroundPainter.lowerColor;
  static const _ballRadius = 46.0;
  static const _pokemonSize = 104.0;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Based on the full screen height so the band doesn't jump when the
    // keyboard opens and the viewport shrinks.
    final headerHeight =
        media.padding.top + (media.size.height * 0.26).clamp(150.0, 230.0);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: lowerColor,
        body: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    CustomPaint(
                      painter: PokeBallBackgroundPainter(
                        palette: palette,
                        bandCenter: headerHeight,
                      ),
                      child: Column(
                        children: [
                          SizedBox(
                            height: headerHeight,
                            child: Padding(
                              padding: EdgeInsets.only(top: media.padding.top),
                              child: _Header(subtitle: subtitle),
                            ),
                          ),
                          const SizedBox(height: _ballRadius + 20),
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              20,
                              0,
                              20,
                              24 + media.padding.bottom,
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 420,
                                ),
                                child: _TradingCard(child: child),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (pokemonId != null)
                      Positioned(
                        top:
                            headerHeight -
                            PokeBallBackgroundPainter.bandHeight / 2 -
                            _pokemonSize,
                        left: 8,
                        child: PokemonArtwork(id: pokemonId!, size: _pokemonSize),
                      ),
                    Positioned(
                      top: headerHeight - _ballRadius,
                      left: 0,
                      right: 0,
                      child: const Center(child: _BandBall()),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A Pokémon's official artwork from PokéAPI, mirrored so it faces right
/// (towards the middle of the page when it stands on the left).
///
/// Fades in once loaded. If the image can't load (offline, or in widget
/// tests) the space just stays empty.
class PokemonArtwork extends StatelessWidget {
  const PokemonArtwork({super.key, required this.id, required this.size});

  final int id;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Transform.flip(
      flipX: true,
      child: Image.network(
        'https://raw.githubusercontent.com/PokeAPI/sprites/master/sprites/'
        'pokemon/other/official-artwork/$id.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        alignment: Alignment.bottomCenter,
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) return child;
          return AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: const Duration(milliseconds: 400),
            child: child,
          );
        },
        errorBuilder: (context, error, stackTrace) =>
            SizedBox(width: size, height: size),
      ),
    );
  }
}

/// The spinning Poké Ball sitting on the band, with a soft shadow so it
/// looks like it is resting on the page.
class _BandBall extends StatelessWidget {
  const _BandBall();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: SpinningPokeBall(
        size: PokemonAuthBackground._ballRadius * 2,
        period: const Duration(seconds: 12),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.subtitle});

  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        24,
        0,
        24,
        PokemonAuthBackground._ballRadius + 8,
      ),
      // The header height is fixed to line up with the band, so shrink the
      // text instead of overflowing on small screens or with large fonts.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Poki App',
              textAlign: TextAlign.center,
              style: textTheme.displaySmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
                shadows: const [
                  Shadow(
                    color: Color(0x66000000),
                    offset: Offset(0, 2),
                    blurRadius: 4,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(
                color: AppColors.yellow,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// White panel with a gold border, like the frame of a trading card.
///
/// Also gives the form inside it the shared field and button styles.
class _TradingCard extends StatelessWidget {
  const _TradingCard({required this.child});

  final Widget child;

  static const _navy = Color(0xFF003A70);
  static const _accentBlue = Color(0xFF3D7DCA);

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFD5DAEA)),
    );

    final cardTheme = base.copyWith(
      colorScheme: base.colorScheme.copyWith(primary: _accentBlue),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: _accentBlue,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF2F4FA),
        prefixIconColor: _navy.withValues(alpha: 0.7),
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: const BorderSide(color: _accentBlue, width: 2),
        ),
        errorBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: base.colorScheme.error),
        ),
        focusedErrorBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: base.colorScheme.error, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.yellow,
          foregroundColor: _navy,
          disabledBackgroundColor: AppColors.yellow.withValues(alpha: 0.6),
          minimumSize: const Size.fromHeight(52),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFC7A008), width: 1.5),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: _accentBlue,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: _navy),
    );

    return TradingCardFrame(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
      child: Theme(data: cardTheme, child: child),
    );
  }
}

/// White panel with a gold gradient border and a soft shadow, like the
/// frame of a trading card.
class TradingCardFrame extends StatelessWidget {
  const TradingCardFrame({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;

  /// Space between the gold border and [child].
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFDE59), AppColors.yellow, Color(0xFFE0A800)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Paints the colored top, the black band, and faint Poké Ball watermarks.
/// The spinning ball on the band is a widget on top of this.
///
/// Also used behind the camera screens. There, [window] cuts a hole in the
/// background so the live camera feed underneath shows through.
class PokeBallBackgroundPainter extends CustomPainter {
  const PokeBallBackgroundPainter({
    required this.palette,
    required this.bandCenter,
    this.window,
  });

  final PokemonAuthPalette palette;

  /// Distance from the top to the middle of the black band.
  final double bandCenter;

  /// Area left transparent, or null to paint everywhere.
  final RRect? window;

  static const bandHeight = 14.0;
  static const _black = Color(0xFF1B1B1F);

  /// The light lower half.
  static const lowerColor = Color(0xFFF4F5FB);

  @override
  void paint(Canvas canvas, Size size) {
    final window = this.window;
    if (window != null) canvas.saveLayer(Offset.zero & size, Paint());

    canvas.drawRect(Offset.zero & size, Paint()..color = lowerColor);
    final topRect = Rect.fromLTWH(0, 0, size.width, bandCenter);

    canvas.drawRect(
      topRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.top, palette.bottom],
        ).createShader(topRect),
    );

    // Large faint Poké Ball, cropped by the top section.
    canvas.save();
    canvas.clipRect(topRect);
    final watermarkRadius = math.max(size.width * 0.42, bandCenter * 0.75);
    _drawPokeBallOutline(
      canvas,
      Offset(size.width * 0.92, bandCenter * 0.32),
      watermarkRadius,
      Colors.white.withValues(alpha: 0.10),
    );
    canvas.restore();

    // Same watermark, smaller, peeking in at the bottom left.
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, bandCenter, size.width, size.height));
    _drawPokeBallOutline(
      canvas,
      Offset(size.width * 0.02, size.height - 30),
      size.width * 0.28,
      _black.withValues(alpha: 0.05),
    );
    canvas.restore();

    // Black band across the middle of the "ball".
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(size.width / 2, bandCenter),
        width: size.width,
        height: bandHeight,
      ),
      Paint()..color = _black,
    );

    if (window != null) {
      canvas.drawRRect(window, Paint()..blendMode = BlendMode.clear);
      canvas.restore();
    }
  }

  void _drawPokeBallOutline(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
  ) {
    final stroke = radius * 0.09;
    final buttonRadius = radius * 0.3;

    // Draw the parts opaque in one layer and apply the transparency once,
    // so the spots where the band meets the rings don't show as darker
    // overlaps.
    canvas.saveLayer(
      Rect.fromCircle(center: center, radius: radius + stroke),
      Paint()..color = Color.fromRGBO(0, 0, 0, color.a),
    );
    final paint = Paint()
      ..color = color.withValues(alpha: 1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;

    canvas.drawCircle(center, radius, paint);
    canvas.drawCircle(center, buttonRadius, paint);
    canvas.drawCircle(
      center,
      buttonRadius * 0.45,
      paint..style = PaintingStyle.fill,
    );
    paint.style = PaintingStyle.stroke;
    // Band to either side of the button.
    canvas.drawLine(
      center.translate(-radius, 0),
      center.translate(-buttonRadius, 0),
      paint,
    );
    canvas.drawLine(
      center.translate(buttonRadius, 0),
      center.translate(radius, 0),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(PokeBallBackgroundPainter oldDelegate) =>
      oldDelegate.palette != palette ||
      oldDelegate.bandCenter != bandCenter ||
      oldDelegate.window != window;
}
