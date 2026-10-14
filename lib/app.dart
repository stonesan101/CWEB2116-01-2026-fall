import 'package:flutter/material.dart';

import 'app_routes.dart';
import 'models/user_session.dart';
import 'theme/app_theme.dart';
import 'screens/auth/auth_service.dart';
import 'screens/auth/http_auth_service.dart';
import 'screens/auth/login_screen.dart';
import 'screens/home/main_shell.dart';
import 'screens/scan/camera_screen.dart';
import 'screens/scan/result_screen.dart';
import 'screens/scan/scan_screen.dart';
import 'screens/auth/register_screen.dart';
import 'services/identify_api.dart';

class ObjectScannerApp extends StatelessWidget {
  ObjectScannerApp({
    Key? key,
    required String baseUrl,
    UserSession session = UserSession.mock,
  }) : this._(key, HttpAuthService(baseUrl: baseUrl), baseUrl, session);

  ObjectScannerApp._(Key? key, this._auth, String baseUrl, this.session)
      : _identifyApi = IdentifyApi(
          baseUrl: Uri.parse(baseUrl),
          tokenProvider: _auth.getToken,
        ),
        super(key: key);

  final AuthService _auth;
  final IdentifyApi _identifyApi;
  final UserSession session;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Poki App',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: MainShell(authService: _auth, session: session),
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
        AppRoutes.home: (context) =>
            MainShell(authService: _auth, session: session),
        AppRoutes.scan: (_) => ScanScreen(identifyApi: _identifyApi),
        AppRoutes.camera: (_) => const CameraScreen(),
        AppRoutes.result: (_) => const ResultScreen(),
      },
    );
  }
}