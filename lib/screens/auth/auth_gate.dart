import 'package:flutter/material.dart';

import '../../models/user_session.dart';
import 'login_screen.dart';

/// Wraps screens that require a signed-in user.
///
/// With the local mock session the user is always signed in. Once the auth
/// API is connected, an expired or missing session lands on Login instead of
/// the protected screen.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key, required this.session, required this.child});

  final UserSession session;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return session.isSignedIn ? child : const LoginScreen();
  }
}
