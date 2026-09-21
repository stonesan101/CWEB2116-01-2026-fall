import 'package:flutter/material.dart';

import 'login/auth_service.dart';
import 'login/login_screen.dart';
import 'login/register_screen.dart';

void main() => runApp(MyApp());

class MyApp extends StatelessWidget {
  MyApp({super.key});

  final AuthService _auth = FakeAuthService();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Login Tab',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: Builder(
        builder: (context) => LoginScreen(
          authService: _auth,
          onLoginSuccess: () => _goToWelcome(context),
          onRegisterTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (registerContext) => RegisterScreen(
                  authService: _auth,
                  onRegisterSuccess: () => _goToWelcome(registerContext),
                  onLoginTap: () => Navigator.of(registerContext).pop(),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _goToWelcome(BuildContext context) {
    // Clear the whole stack so Back doesn't return to login/register.
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => const Scaffold(
          body: Center(child: Text('Welcome')),
        ),
      ),
      (route) => false,
    );
  }
}