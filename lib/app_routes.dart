import 'package:flutter/widgets.dart';

abstract final class AppRoutes {
  static const login = '/login';
  static const register = '/register';
  static const home = '/home';
  static const scan = '/scan';
  static const camera = '/camera';
  static const result = '/result';
}

/// Route arguments for [AppRoutes.login].
class LoginRouteArgs {
  const LoginRouteArgs({this.returnOnSuccess = false});

  /// Go back to the screen that opened Login (popping `true`) instead of
  /// restarting at Home, e.g. to finish saving a scan (Story #48).
  final bool returnOnSuccess;
}

/// Lets screens notice when a route above them closes, e.g. to pick up a
/// login that happened on top of them.
final appRouteObserver = RouteObserver<ModalRoute<void>>();
