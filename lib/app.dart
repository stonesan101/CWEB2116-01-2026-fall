import 'package:flutter/material.dart';

import 'app_routes.dart';
import 'theme/app_theme.dart';
import 'screens/auth/auth_service.dart';
import 'screens/auth/http_auth_service.dart';
import 'screens/auth/login_screen.dart';
import 'screens/home/main_shell.dart';
import 'screens/scan/camera_screen.dart';
import 'screens/scan/result_screen.dart';
import 'screens/scan/scan_screen.dart';
import 'screens/auth/register_screen.dart';

class ObjectScannerApp extends StatelessWidget {
  ObjectScannerApp({super.key, required String baseUrl})
      : _auth = HttpAuthService(baseUrl: baseUrl);

  // One shared instance so a logged-in session is consistent across the app.
  final AuthService _auth;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Poki App',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      // TEMP: start on Home for device testing; switch back to AppRoutes.login.
      initialRoute: AppRoutes.home,
      routes: {
        AppRoutes.login: (context) => LoginScreen(
              authService: _auth,
              onLoginSuccess: () => Navigator.of(context)
                  .pushNamedAndRemoveUntil(AppRoutes.home, (route) => false),
              onRegisterTap: () =>
                  Navigator.of(context).pushNamed(AppRoutes.register),
            ),
        AppRoutes.register: (context) => RegisterScreen(
              authService: _auth,
              onRegisterSuccess: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Account created. Please log in.'),
                  ),
                );
                Navigator.of(context).pop();
              },
              onLoginTap: () => Navigator.of(context).pop(),
            ),
        AppRoutes.home: (_) => const MainShell(),
        AppRoutes.scan: (_) => const ScanScreen(),
        AppRoutes.camera: (_) => const CameraScreen(),
        AppRoutes.result: (_) => const ResultScreen(),
      },
    );
  }
}