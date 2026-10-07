import 'package:flutter/material.dart';

import 'app_routes.dart';
import 'models/user_session.dart';
import 'theme/app_theme.dart';
import 'screens/auth/auth_gate.dart';
import 'screens/auth/login_screen.dart';
import 'screens/home/main_shell.dart';
import 'screens/scan/camera_screen.dart';
import 'screens/scan/result_screen.dart';
import 'screens/scan/scan_screen.dart';
import 'screens/auth/register_screen.dart';

class ObjectScannerApp extends StatelessWidget {
  const ObjectScannerApp({super.key, this.session = UserSession.mock});

  final UserSession session;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Poki App',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      // TEMP: start on Home for device testing; switch back to AppRoutes.login.
      initialRoute: AppRoutes.home,
      routes: {
        AppRoutes.login: (_) => const LoginScreen(),
        AppRoutes.register: (_) => const RegisterScreen(),
        AppRoutes.home: (_) => AuthGate(
              session: session,
              child: MainShell(session: session),
            ),
        AppRoutes.scan: (_) => const ScanScreen(),
        AppRoutes.camera: (_) => const CameraScreen(),
        AppRoutes.result: (_) => const ResultScreen(),
      },
    );
  }
}