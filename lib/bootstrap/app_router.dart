// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/bootstrap_provider.dart';
import '../core/providers/login_state_provider.dart';
import '../features/accounts/account_actions.dart';
import '../features/accounts/account_sync.dart';
import '../features/auth/login_screen.dart';
import '../features/chat/chat_prefs_effects.dart';
import '../features/common/app_error_view.dart';
import '../features/common/app_splash.dart';
import '../features/shell/home_shell.dart';
import '../l10n/l10n.dart';

/// Decides what the app shows: splash while the session is restored, then
/// either the login screen or the main shell.
class AppRouter extends ConsumerWidget {
  const AppRouter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bootstrap = ref.watch(bootstrapProvider);
    final accounts = ref.watch(accountActionsProvider);
    // Records the live session in the account list. Self-guarding: it does
    // nothing until somebody is signed in.
    ref.watch(accountSyncProvider);
    // Clock format, receipt privacy and presence, wherever they are needed.
    ref.watch(chatPrefsEffectsProvider);

    // An account switch replaces the client under everything below, so the
    // shell is taken down for the duration rather than left to rebuild against
    // a client that is being disposed.
    if (accounts.swapping) {
      return AppSplash(message: accounts.message ?? l10n.switchingAccount);
    }

    if (accounts.error case final error?) {
      return AppErrorView(
        title: l10n.couldNotSwitchAccount,
        error: error,
        onRetry: () => ref.read(accountActionsProvider.notifier).dismissError(),
      );
    }

    final view = bootstrap.when(
      loading: () => AppSplash(message: l10n.restoringSession),
      error: (error, _) => AppErrorView(
        title: l10n.couldNotStart,
        error: error,
        onRetry: () => ref.invalidate(bootstrapProvider),
      ),
      data: (_) => ref.watch(isLoggedInProvider)
          ? const HomeShell()
          : const LoginScreen(),
    );
    // Whatever keeps the account keeps the shell, with what is being written.
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: accounts.busy, child: view),
        if (accounts.busy) AppSplash(message: accounts.message),
      ],
    );
  }
}
