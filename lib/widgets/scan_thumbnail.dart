import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Small rounded thumbnail of a scan (History and Home's Recent Scans).
/// Falls back to the Poké Ball when there is no photo (mock data) or the
/// bytes cannot be decoded.
class ScanThumbnail extends StatelessWidget {
  const ScanThumbnail({super.key, required this.bytes, this.size = 56});

  final Uint8List? bytes;
  final double size;

  @override
  Widget build(BuildContext context) {
    const fallback = Image(
      image: AssetImage('assets/images/poke_ball.png'),
      fit: BoxFit.contain,
    );
    final image = bytes;
    final hasImage = image != null && image.isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: size,
        height: size,
        color: AppColors.background,
        padding: hasImage ? EdgeInsets.zero : const EdgeInsets.all(8),
        child: hasImage
            ? Image.memory(
                image,
                fit: BoxFit.cover,
                // Decoded small: photos can be several megabytes.
                cacheWidth: (size * 2 * MediaQuery.devicePixelRatioOf(context))
                    .ceil(),
                errorBuilder: (_, _, _) =>
                    const Padding(padding: EdgeInsets.all(8), child: fallback),
              )
            : fallback,
      ),
    );
  }
}
