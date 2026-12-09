import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/app_preferences.dart';
import '../../theme/app_theme.dart';
import '../auth/auth_service.dart';

/// Profile, app preferences, app information and sign out.
///
/// Guests see the preferences and app information too, with Log in and
/// Create account in place of the profile and Sign out (Story #48).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.authService,
    required this.preferences,
    this.onSignedOut,
  });

  final AuthService authService;

  /// Shared app-wide so switch values survive leaving this tab.
  final AppPreferences preferences;

  /// Called after signing out, before Login opens (clears cached history).
  final VoidCallback? onSignedOut;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Matches `version` in pubspec.yaml.
  static const _appVersion = '1.0.0';

  late final Future<({bool loggedIn, String? name})> _authState;

  @override
  void initState() {
    super.initState();
    _authState = _loadAuthState();
  }

  Future<({bool loggedIn, String? name})> _loadAuthState() async {
    final loggedIn = await widget.authService.isLoggedIn();
    final name = loggedIn ? await widget.authService.getDisplayName() : null;
    return (loggedIn: loggedIn, name: name);
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Sign out?',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: const Text(
          'You can keep using the app as a guest. Log in again to save scans.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textSecondary,
            ),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.red,
              foregroundColor: AppColors.textPrimary,
            ),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await widget.authService.signOut();
    widget.onSignedOut?.call();
    if (!mounted) return;
    Navigator.of(context)
        .pushNamedAndRemoveUntil(AppRoutes.login, (route) => false);
  }

  /// A new account still has to log in, so Login opens after Register.
  Future<void> _createAccount() async {
    final created = await Navigator.pushNamed(context, AppRoutes.register);
    if (created == true && mounted) {
      await Navigator.pushNamed(context, AppRoutes.login);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Same glow background and transparent header as the Home dashboard.
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(-0.6, -1.1),
          radius: 1.3,
          colors: [AppColors.glow, AppColors.background],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: Colors.transparent,
          foregroundColor: AppColors.textPrimary,
          scrolledUnderElevation: 0,
          title: const Text(
            'Settings',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
        ),
        body: FutureBuilder<({bool loggedIn, String? name})>(
          future: _authState,
          builder: (context, snapshot) {
            // Show nothing protected until the session check has finished,
            // so signed-out users never see a flash of their settings.
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(
                child: CircularProgressIndicator(color: AppColors.yellow),
              );
            }

            // A failed check counts as signed out.
            final signedIn = snapshot.data?.loggedIn ?? false;
            final name = snapshot.data?.name ?? 'Trainer';

            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (signedIn)
                  _ProfileCard(name: name)
                else
                  _GuestCard(
                    onLogIn: () =>
                        Navigator.pushNamed(context, AppRoutes.login),
                    onCreateAccount: _createAccount,
                  ),
                const SizedBox(height: 28),

                const _SectionTitle('Preferences'),
                const SizedBox(height: 12),
                ListenableBuilder(
                  listenable: widget.preferences,
                  builder: (context, _) => _SettingsCard(
                    children: [
                      _SwitchRow(
                        icon: Icons.animation,
                        title: 'Animations',
                        subtitle: 'Motion on the Home dashboard',
                        value: widget.preferences.animations,
                        onChanged: (v) => widget.preferences.animations = v,
                      ),
                      _SwitchRow(
                        icon: Icons.vibration,
                        title: 'Vibration',
                        subtitle: 'Vibrate when a card is captured',
                        value: widget.preferences.vibration,
                        onChanged: (v) => widget.preferences.vibration = v,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),

                const _SectionTitle('About'),
                const SizedBox(height: 12),
                const _SettingsCard(
                  children: [
                    _InfoRow(
                      icon: Icons.catching_pokemon,
                      title: 'App',
                      value: 'Poki App',
                    ),
                    _InfoRow(
                      icon: Icons.info_outline,
                      title: 'Version',
                      value: _appVersion,
                    ),
                  ],
                ),
                if (signedIn) ...[
                  const SizedBox(height: 28),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.red,
                      side: const BorderSide(color: AppColors.red),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _confirmSignOut,
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign out'),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Avatar, display name and sign-in status. The email is deliberately not
/// shown.
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: Colors.black,
      shape: AppShapes.card,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              radius: 30,
              backgroundColor: AppColors.yellow,
              foregroundColor: AppColors.surface,
              child: Text(
                name.isEmpty ? '?' : name.characters.first.toUpperCase(),
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Icon(
                          Icons.circle,
                          size: 10,
                          color: AppColors.online,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Signed in',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown to guests in place of the profile: what an account adds, with
/// Log in and Create account.
class _GuestCard extends StatelessWidget {
  const _GuestCard({required this.onLogIn, required this.onCreateAccount});

  final VoidCallback onLogIn;
  final VoidCallback onCreateAccount;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: AppColors.shadow,
      shape: AppShapes.card,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const CircleAvatar(
                  radius: 30,
                  backgroundColor: AppColors.background,
                  foregroundColor: AppColors.yellow,
                  child: Icon(Icons.person_outline, size: 32),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Guest',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Log in to save your scans.',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.yellow,
                foregroundColor: AppColors.surface,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: onLogIn,
              icon: const Icon(Icons.login),
              label: const Text('Log in'),
            ),
            const SizedBox(height: 8),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: AppColors.yellow),
              onPressed: onCreateAccount,
              child: const Text('Create account'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dark rounded card holding a group of rows, separated by faint dividers.
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      elevation: 6,
      shadowColor: Colors.black,
      shape: AppShapes.card,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 56,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      value: value,
      onChanged: onChanged,
      secondary: Icon(icon, color: AppColors.yellow),
      activeThumbColor: AppColors.surface,
      activeTrackColor: AppColors.yellow,
      inactiveThumbColor: AppColors.textSecondary,
      inactiveTrackColor: AppColors.background,
      title: Text(
        title,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: AppColors.textSecondary),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: AppColors.yellow),
      title: Text(
        title,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      trailing: Text(
        value,
        style: const TextStyle(color: AppColors.textSecondary),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.titleLarge
          ?.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.bold),
    );
  }
}
