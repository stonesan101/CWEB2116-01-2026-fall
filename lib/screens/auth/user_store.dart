abstract class UserStore {
  Future<bool> exists(String email);
  Future<String?> getPasswordHash(String email);

  /// Throws [DuplicateEmail] when the email is already registered.
  Future<void> save(String email, String passwordHash, String name);
  Future<String?> getName(String email);
  Future<bool> isAdmin(String email);

  /// Changes the display name. False when there is no such user.
  Future<bool> updateName(String email, String name);

  /// Deletes the account. False when there is no such user.
  Future<bool> delete(String email);
}

/// The email is already registered (e.g. two sign-ups racing each other).
class DuplicateEmail implements Exception {
  const DuplicateEmail();
}

/// The store can't be reached or failed (Story #12). [reason] is for the
/// server log only and is never sent to the client.
class UserStoreUnavailable implements Exception {
  const UserStoreUnavailable(this.reason);

  final String reason;

  @override
  String toString() => 'UserStoreUnavailable: $reason';
}

class InMemoryUserStore implements UserStore {
  final Map<String, ({String passwordHash, String name})> _users = {};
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
    return _users[_normalize(email)]?.passwordHash;
  }

  @override
  Future<void> save(String email, String passwordHash, String name) async {
    if (_users.containsKey(_normalize(email))) throw const DuplicateEmail();
    _users[_normalize(email)] = (passwordHash: passwordHash, name: name);
  }

  @override
  Future<String?> getName(String email) async {
    return _users[_normalize(email)]?.name;
  }

  @override
  Future<bool> isAdmin(String email) async {
    return _admins.contains(_normalize(email));
  }

  @override
  Future<bool> updateName(String email, String name) async {
    final user = _users[_normalize(email)];
    if (user == null) return false;
    _users[_normalize(email)] = (passwordHash: user.passwordHash, name: name);
    return true;
  }

  @override
  Future<bool> delete(String email) async {
    return _users.remove(_normalize(email)) != null;
  }
}
