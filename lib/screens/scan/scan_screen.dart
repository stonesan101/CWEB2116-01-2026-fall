import 'dart:typed_data';

import 'package:flutter/material.dart';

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

/// Identifies [bytes] for the scanner. Seeing the card never needs a login
/// (#100): when the server rejects the saved login (expired, or the account
/// is gone), [onSessionExpired] forgets it and the photo is identified again
/// as a guest. Saving the scan is what asks the user to log in.
Future<IdentifyResult> identifyCard(
  IdentifyApi identifyApi,
  Uint8List bytes, {
  Future<void> Function()? onSessionExpired,
}) async {
  try {
    return await identifyApi.identify(bytes);
  } on IdentifyApiException catch (error) {
    if (!error.isAuthError) rethrow;
  }
  try {
    await onSessionExpired?.call();
  } catch (_) {
    // Forgetting the login failed; the guest scan below still works.
  }
  try {
    return await identifyApi.identify(bytes, asGuest: true);
  } on IdentifyApiException catch (error) {
    // A guest can't log in to fix this, so don't ask them to.
    if (!error.isAuthError) rethrow;
    throw const IdentifyApiException(
        'The card could not be identified. Please try again.');
  }
}

/// Opened by Home's "Start Scanning" button.
///
/// Shows the card-scanning camera. When the user taps "Find Card" the photo is
/// uploaded to `POST /api/identify`, and the screen closes with an
/// [IdentifiedCard], logged in or not. If the upload fails the photo stays on
/// screen so the user can try again or retake it.
class ScanScreen extends StatelessWidget {
  const ScanScreen({
    super.key,
    required this.identifyApi,
    this.wildPokemonLoader,
    this.onSessionExpired,
    this.pickPhoto = pickPhotoFromGallery,
  });

  final IdentifyApi identifyApi;

  /// Picks the random Pokémon whose type colors the capture screens.
  final WildPokemonLoader? wildPokemonLoader;

  /// Forgets a saved login the server rejected, e.g. [AuthService.signOut].
  final Future<void> Function()? onSessionExpired;

  /// Used by "Choose a photo"; replaced in tests.
  final PhotoPicker pickPhoto;

  @override
  Widget build(BuildContext context) {
    return CameraCapturePage(
      wildPokemonLoader: wildPokemonLoader,
      pickPhoto: pickPhoto,
      onSubmit: (CapturedCard card) async {
        final messenger = ScaffoldMessenger.of(context);
        final navigator = Navigator.of(context);
        try {
          final result = await identifyCard(
            identifyApi,
            card.bytes,
            onSessionExpired: onSessionExpired,
          );
          navigator.pop(IdentifiedCard(
            bytes: card.bytes,
            result: result.toScanResult(),
            saved: result.scanId != null,
            scanId: result.scanId?.toString(),
          ));
        } on IdentifyApiException catch (error) {
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(error.message)));
        }
      },
    );
  }
}
