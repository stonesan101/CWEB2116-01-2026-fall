abstract class AuthService {
  Future<String?> logIn(String email, String password);
  Future<String?> register(String name, String email, String password);
  Future<void> signOut();
  Future<bool> isLoggedIn();
  Future<String?> getDisplayName();

  /// The JWT to send to protected API routes, or null when signed out.
  Future<String?> getToken();
}

class FakeAuthService implements AuthService {

  final Map<String, String> users = {};
  final Map<String, String> _names = {};

  String? _currentUser;
  String? get currentUser => _currentUser;
  String _normalize(String email) => email.trim().toLowerCase();

  @override

  Future<String?> logIn(String email, String password) async {
    await Future.delayed(const Duration(seconds: 1));

    final key = _normalize(email);
    final storedPassword = users[key];

    if (storedPassword == null || storedPassword != password)
    {
      return 'Invalid email or password';
    }

    _currentUser = key;
    return null; // successful login
  }

  @override
  Future<String?> register(String name, String email, String password) async {
    await Future.delayed(const Duration(seconds: 1));
    final key = _normalize(email);

    if (users.containsKey(key)) {
      return 'Could not create an account.';
    }

    users[key] = password;
    _names[key] = name;

    return null; //successful registration
  }

  @override
  Future<void> signOut() async {
    await Future.delayed(const Duration(milliseconds: 300));
    _currentUser = null;
  }

  @override
  Future<bool> isLoggedIn() async {
    return _currentUser != null;
  }

  @override
  Future<String?> getDisplayName() async {
    if (_currentUser == null) return null;
    return _names[_currentUser];
  }

  @override
  Future<String?> getToken() async => null;
}