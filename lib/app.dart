import 'package:flutter/material.dart';
import 'services/health_api.dart';
import 'app_routes.dart';
import 'models/app_preferences.dart';
import 'models/user_session.dart';
import 'services/api_scan_history_repository.dart';
import 'services/scan_history_repository.dart';
import 'theme/app_theme.dart';
import 'screens/auth/auth_service.dart';
import 'screens/auth/http_auth_service.dart';
import 'screens/auth/login_screen.dart';
import 'screens/home/main_shell.dart';
import 'screens/scan/camera_screen.dart';
import 'screens/scan/result_screen.dart';
import 'screens/scan/scan_screen.dart';
import 'screens/auth/register_screen.dart';
import 'services/card_details_api.dart';
import 'services/feedback_api.dart';
import 'services/identify_api.dart';
import 'services/random_pokemon_api.dart';
import 'config/app_config.dart';

/// The real backend health check (#10, #54). Logs only the result, e.g.
/// "Backend health: healthy", in the `flutter run` terminal. Tests pass a fake
/// check instead, so they make no network request and print nothing.
HealthChecker _loggedHealthCheck(String baseUrl) {
  final api = HealthApi(baseUrl: Uri.parse(baseUrl));
  return () async {
    final status = await api.check();
    debugPrint('Backend health: ${status.name}');
    return status;
  };
}

class ObjectScannerApp extends StatelessWidget {
  ObjectScannerApp({
    Key? key,
    required String baseUrl,
    UserSession session = UserSession.mock,
    AppPreferences? preferences,
    ScanHistoryRepository? historyRepository,
    CardDetailsLoader? cardDetailsLoader,
    HealthChecker? healthChecker,
  }) : this._(key, HttpAuthService(baseUrl: baseUrl), baseUrl, session,
            preferences ?? AppPreferences(), historyRepository,
            cardDetailsLoader, healthChecker);

  ObjectScannerApp._(Key? key, this._auth, String baseUrl, this.session,
      this._preferences, this._historyOverride, CardDetailsLoader? cardDetails,
      HealthChecker? healthChecker) // NEW
      : _cardDetails = cardDetails ??
            CardDetailsApi(baseUrl: Uri.parse(AppConfig.tcgDexBaseUrl)).fetch,
        _healthChecker = healthChecker ?? _loggedHealthCheck(baseUrl),
        _baseUrl = Uri.parse(baseUrl),
        _identifyApi = IdentifyApi(
          baseUrl: Uri.parse(baseUrl),
          tokenProvider: _auth.getToken,
        ),
        _feedback = FeedbackApi(
          baseUrl: Uri.parse(baseUrl),
          tokenProvider: _auth.getToken,
        ),
        super(key: key);

  final AuthService _auth;
  final Uri _baseUrl;
  final IdentifyApi _identifyApi;

  /// Saves answers to "Was this correct?" (Story #58).
  final FeedbackApi _feedback;
  final HealthChecker _healthChecker;

  /// Looks up the matched card on TCGdex for the Result screen (Story #53).
  final CardDetailsLoader _cardDetails;
  final RandomPokemonApi _randomPokemonApi = RandomPokemonApi();

  /// Saved preferences loaded in main(); in-memory defaults when not given.
  final AppPreferences _preferences;

  /// The user's past scans on the server (Story #56).
  final ScanHistoryRepository? _historyOverride;
  late final ScanHistoryRepository _history =
      _historyOverride ??
      ApiScanHistoryRepository(
        baseUrl: _baseUrl,
        tokenProvider: _auth.getToken,
        identifyApi: _identifyApi,
      );
  final UserSession session;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Poki App',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      navigatorObservers: [appRouteObserver],
      home: MainShell(
        authService: _auth,
        session: session,
        preferences: _preferences,
        historyRepository: _history,
        healthChecker: _healthChecker,
      ),
      routes: {
        AppRoutes.login: (context) {
          final args = ModalRoute.of(context)?.settings.arguments;
          final returnOnSuccess =
              args is LoginRouteArgs && args.returnOnSuccess;
          return LoginScreen(
            authService: _auth,
            onLoginSuccess: () {
              final navigator = Navigator.of(context);
              if (returnOnSuccess) {
                navigator.pop(true);
              } else {
                navigator.pushNamedAndRemoveUntil(
                    AppRoutes.home, (route) => false);
              }
            },
            onRegisterTap: () =>
                Navigator.of(context).pushNamed(AppRoutes.register),
            // Guests can use the whole app (Story #48).
            onContinueAsGuest: () {
              final navigator = Navigator.of(context);
              if (navigator.canPop()) {
                navigator.pop(false);
              } else {
                navigator.pushNamedAndRemoveUntil(
                    AppRoutes.home, (route) => false);
              }
            },
          );
        },
        AppRoutes.register: (context) => RegisterScreen(
              authService: _auth,
              onRegisterSuccess: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Account created. Please log in.'),
                  ),
                );
                Navigator.of(context).pop(true);
              },
              onLoginTap: () => Navigator.of(context).pop(),
            ),
        AppRoutes.home: (context) => MainShell(
              authService: _auth,
              session: session,
              preferences: _preferences,
              historyRepository: _history,
              healthChecker: _healthChecker,
            ),
        AppRoutes.scan: (_) => ScanScreen(
              identifyApi: _identifyApi,
              // A rejected login is forgotten so the card still shows (#100).
              onSessionExpired: () async {
                await _auth.signOut();
                _history.clear();
              },
              wildPokemonLoader: _randomPokemonApi.fetchRandom,
            ),
        AppRoutes.camera: (_) => const CameraScreen(),
        AppRoutes.result: (context) {
          final args = ModalRoute.of(context)?.settings.arguments;
          final resultArgs =
              args is ResultScreenArgs ? args : const ResultScreenArgs();
          return ResultScreen(
            authService: _auth,
            imageBytes: resultArgs.imageBytes,
            result: resultArgs.result,
            loadCardDetails: _cardDetails,
            askForVariant: resultArgs.canSave,
            historyRepository: resultArgs.canSave ? _history : null,
            saved: resultArgs.saved,
            scanId: resultArgs.scanId,
            feedback: resultArgs.feedback,
            saveFeedback: _feedback.send,
            // Card search (#57) isn't built yet; the picker says so.
            searchCards: null,
          );
        },
      },
    );
  }
}