import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Shown instead of a protected screen when there is no signed-in session.
class SignInRequired extends StatelessWidget {
  const SignInRequired({
    super.key,
    required this.message,
    required this.onLogIn,
  });

  /// Explains what the user gets by logging in.
  final String message;
  final VoidCallback onLogIn;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircleAvatar(
              radius: 36,
              backgroundColor: AppColors.surface,
              child: Icon(
                Icons.lock_outline,
                size: 36,
                color: AppColors.yellow,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Sign in required',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.yellow,
                foregroundColor: AppColors.surface,
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 14,
                ),
              ),
              onPressed: onLogIn,
              icon: const Icon(Icons.login),
              label: const Text('Log in'),
            ),
          ],
        ),
      ),
    );
  }
}
