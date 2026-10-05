abstract class UserStore {
  Future<bool> exists(String email);
  Future<String?> getPasswordHash(String email);
  Future<void> save(String email, String passwordHash);
  Future<bool> isAdmin(String email);
}

class InMemoryUserStore implements UserStore {
  final Map<String, String> _users = {};
  final Set<String> _admins;

  InMemoryUserStore({Set<String> admins = const {}})
      : _admins = admins.map((e) => e.trim().toLowerCase()).toSet();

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

  @override
  Future<bool> isAdmin(String email) async {
    return _admins.contains(_normalize(email));
  }
}