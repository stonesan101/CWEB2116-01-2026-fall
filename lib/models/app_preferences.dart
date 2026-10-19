import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-wide user preferences, shared by every screen.
///
/// Lives for the whole app session so values survive switching tabs, and is
/// saved on the device so values survive restarting the app.
class AppPreferences extends ChangeNotifier {
  /// In-memory only. Used by tests and as a fallback; [load] gives a saved
  /// instance.
  AppPreferences({
    this._store,
    this._animations = true,
    this._vibration = true,
  });

  static const _animationsKey = 'pref_animations';
  static const _vibrationKey = 'pref_vibration';

  /// Reads the saved values from the device. Missing values default to on.
  static Future<AppPreferences> load() async {
    final store = await SharedPreferences.getInstance();
    return AppPreferences(
      store: store,
      animations: store.getBool(_animationsKey) ?? true,
      vibration: store.getBool(_vibrationKey) ?? true,
    );
  }

  final SharedPreferences? _store;
  bool _animations;
  bool _vibration;

  bool get animations => _animations;
  set animations(bool value) {
    if (value == _animations) return;
    _animations = value;
    unawaited(_store?.setBool(_animationsKey, value));
    notifyListeners();
  }

  bool get vibration => _vibration;
  set vibration(bool value) {
    if (value == _vibration) return;
    _vibration = value;
    unawaited(_store?.setBool(_vibrationKey, value));
    notifyListeners();
  }
}
