abstract class UserStore {
  Future<bool> exists(String email);
  Future<String?> getPasswordHash(String email);
  Future<void> save(String email, String passwordHash);
}

class InMemoryUserStore implements UserStore {
  final Map<String, String> _users = {};

  String _normalize(String email) => email.trim().toLowerCase();

  @override
  Future<bool> exists(String email) async {
    return _users.containsKey(_normalize(email));
  }

  @override
  Future<String?> getPasswordHash(String email) async {
    return _users[_normalize(email)];
  }

  @override
  Future<void> save(String email, String passwordHash) async {
    _users[_normalize(email)] = passwordHash;
  }
}