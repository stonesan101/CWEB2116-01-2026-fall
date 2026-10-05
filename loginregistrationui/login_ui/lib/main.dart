import 'package:flutter/material.dart';

import 'login/auth_service.dart';
import 'login/http_auth_service.dart';
import 'login/login_screen.dart';
import 'login/register_screen.dart';

void main() => runApp(MyApp());

class MyApp extends StatelessWidget {
  MyApp({super.key});

  final AuthService _auth = HttpAuthService(baseUrl: 'http://localhost:8080');

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Login demo',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: Builder(builder: _buildLogin),
    );
  }

  Widget _buildLogin(BuildContext context) {
    return LoginScreen(
      authService: _auth,
      onLoginSuccess: () => _goToWelcome(context),
      onRegisterTap: () => _openRegister(context),
    );
  }

  void _openRegister(BuildContext loginContext) {
    Navigator.of(loginContext).push(
      MaterialPageRoute(
        builder: (registerContext) => RegisterScreen(
          authService: _auth,
          onRegisterSuccess: () {
            ScaffoldMessenger.of(registerContext).showSnackBar(
              const SnackBar(content: Text('Account created. Please log in.')),
            );
            Navigator.of(registerContext).pop();
          },
          onLoginTap: () => Navigator.of(registerContext).pop(),
        ),
      ),
    );
  }

  void _goToWelcome(BuildContext context) {
    // Clear the whole stack so Back doesn't return to login or register.
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (welcomeContext) => WelcomeScreen(
          onSignOut: () async {
            await _auth.signOut();
            if (!welcomeContext.mounted) return;
            ScaffoldMessenger.of(welcomeContext).showSnackBar(
              const SnackBar(content: Text('Signed out')),
            );
            _goToLogin(welcomeContext);
          },
        ),
      ),
      (route) => false,
    );
  }

  void _goToLogin(BuildContext context) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: _buildLogin),
      (route) => false,
    );
  }
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, required this.onSignOut});

  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Home')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Welcome', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 24),
            FilledButton(onPressed: onSignOut, child: const Text('Sign out')),
          ],
        ),
      ),
    );
  }
}