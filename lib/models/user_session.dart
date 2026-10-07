import 'package:flutter/widgets.dart';

/// The signed-in user as the UI sees it.
///
/// Only holds what the dashboard needs to display. Credentials, tokens and
/// emails stay in the auth layer so they can't leak onto the screen.
class UserSession {
  const UserSession({
    required this.displayName,
    required this.isSignedIn,
    required this.isOffline,
  });

  /// Local stand-in until the auth API is connected. Lets the dashboard run
  /// without a backend.
  static const mock = UserSession(
    displayName: 'Trainer',
    isSignedIn: true,
    isOffline: true,
  );

  final String displayName;
  final bool isSignedIn;

  /// True when the app is running without a backend connection.
  final bool isOffline;

  String get initial =>
      displayName.isEmpty ? '?' : displayName.characters.first.toUpperCase();

  String get statusLabel {
    final signIn = isSignedIn ? 'Signed in' : 'Not signed in';
    return isOffline ? '$signIn · Offline mode' : signIn;
  }
}
