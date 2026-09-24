import 'package:flutter/material.dart';

import 'app_routes.dart';
import 'theme/app_theme.dart';
import 'screens/auth/login_screen.dart';
import 'screens/home/main_shell.dart';
import 'screens/scan/camera_screen.dart';
import 'screens/scan/result_screen.dart';
import 'screens/scan/scan_screen.dart';
import 'screens/auth/register_screen.dart';

class ObjectScannerApp extends StatelessWidget {
  const ObjectScannerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PokéCard Scanner',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      initialRoute: AppRoutes.login,
      routes: {
        AppRoutes.login: (_) => const LoginScreen(),
        AppRoutes.register: (_) => const RegisterScreen(),
        AppRoutes.home: (_) => const MainShell(),
        AppRoutes.scan: (_) => const ScanScreen(),
        AppRoutes.camera: (_) => const CameraScreen(),
        AppRoutes.result: (_) => const ResultScreen(),
      },
    );
  }
}