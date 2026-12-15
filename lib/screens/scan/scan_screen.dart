import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/scan_result.dart';
import '../../services/identify_api.dart';
import '../../services/random_pokemon_api.dart';
import 'camera_capture_page.dart';

/// What [ScanScreen] closes with: the photo and what the server identified.
class IdentifiedCard {
  const IdentifiedCard({
    required this.bytes,
    required this.result,
    this.saved = false,
    this.scanId,
  });

  final Uint8List bytes;
  final ScanResult result;

  /// Whether the server already saved the scan to History.
  final bool saved;

  /// The saved scan, for "Was this correct?" (Story #58).
  final String? scanId;
}

/// Opened by Home's "Start Scanning" button.
///
/// Shows the card-scanning camera. When the user taps "Find Card" the photo is
/// uploaded to `POST /api/identify`, and the screen closes with an
/// [IdentifiedCard]. If the upload fails the photo stays on screen so the
/// user can try again or retake it.
class ScanScreen extends StatelessWidget {
  const ScanScreen({
    super.key,
    required this.identifyApi,
    this.wildPokemonLoader,
  });

  final IdentifyApi identifyApi;

  /// Picks the random Pokémon whose type colors the capture screens.
  final WildPokemonLoader? wildPokemonLoader;

  @override
  Widget build(BuildContext context) {
    return CameraCapturePage(
      wildPokemonLoader: wildPokemonLoader,
      onSubmit: (CapturedCard card) async {
        final messenger = ScaffoldMessenger.of(context);
        final navigator = Navigator.of(context);
        try {
          final result = await identifyApi.identify(card.bytes);
          navigator.pop(IdentifiedCard(
            bytes: card.bytes,
            result: result.toScanResult(),
            saved: result.scanId != null,
            scanId: result.scanId?.toString(),
          ));
        } on IdentifyApiException catch (error) {
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(
              content: Text(error.message),
              action: error.isAuthError
                  ? SnackBarAction(
                      label: 'Log in',
                      onPressed: () => navigator.pushNamed(AppRoutes.login),
                    )
                  : null,
            ));
        }
      },
    );
  }
}
