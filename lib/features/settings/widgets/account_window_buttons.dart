// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_entry.dart';
import '../../accounts/account_windows.dart';
import '../../accounts/browser_session.dart';

/// Whether another Hardline window has [entry]'s account open right now.
///
/// False until the first answer is in: the buttons it hides are refused by
/// the account lock anyway, so guessing "free" costs at most an error message.
///
/// In a browser, also true for an account that does not stay logged in: it
/// belongs to the tab it is on screen in, or is on its way out with a tab
/// that closed (`canSwitchTo`).
bool accountOpenElsewhere(WidgetRef ref, AccountEntry entry) =>
    (kIsWeb && !canSwitchTo(entry.storageKey)) ||
    (ref
            .watch(accountsOpenElsewhereProvider)
            .value
            ?.contains(entry.storageKey) ??
        false);

/// Opens [entry]'s account in a Hardline window of its own.
class OpenInNewWindowButton extends StatelessWidget {
  const OpenInNewWindowButton({super.key, required this.entry});

  final AccountEntry entry;

  @override
  Widget build(BuildContext context) {
    // A window of its own is a second process of the desktop app. The web
    // build has none to start (yet: a second tab would be its counterpart).
    if (kIsWeb) return const SizedBox.shrink();
    return IconButton(
      key: Key('account_open_window_${entry.userId}'),
      tooltip: l10n.openInNewWindow,
      onPressed: () async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        try {
          await openAccountInNewWindow(entry.storageKey);
        } catch (error) {
          messenger?.showSnackBar(
            SnackBar(content: Text(l10n.couldNotOpenWindow(error))),
          );
        }
      },
      icon: Icon(Icons.open_in_new, size: 18, color: context.colors.textMuted),
    );
  }
}

/// Stands in for an account's buttons while another window has it open:
/// it can be neither switched to nor signed out of from here.
class OpenElsewhereLabel extends StatelessWidget {
  const OpenElsewhereLabel({super.key});

  @override
  Widget build(BuildContext context) {
    return Text(
      l10n.openInAnotherWindow,
      key: const Key('account_open_elsewhere'),
      style: context.text.timestamp.copyWith(color: context.colors.textMuted),
    );
  }
}
