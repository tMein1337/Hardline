// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_actions.dart';
import '../../accounts/active_client.dart';
import '../sync/settings_sync.dart';
import '../sync/settings_sync_ui.dart';
import '../sync/sync_store.dart';
import '../widgets/settings_layout.dart';
import '../widgets/text_prompt.dart';
import '../widgets/uia_password_prompt.dart';
import '../../../l10n/l10n.dart';

/// The email addresses and phone numbers on the account.
final accountContactsProvider = FutureProvider<List<ThirdPartyIdentifier>>((
  ref,
) async {
  final client = ref.watch(clientProvider);
  return await client.getAccount3PIDs() ?? const [];
});

/// A random secret for one email confirmation, as the spec asks.
String newClientSecret([Random? random]) {
  const chars =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  final r = random ?? Random.secure();
  return List.generate(32, (_) => chars[r.nextInt(chars.length)]).join();
}

/// Email and phone: listed, removable, and email can be added.
///
/// Adding a phone number needs an SMS round trip most homeservers do not
/// offer, so only email is added here.
class AccountContacts extends ConsumerWidget {
  const AccountContacts({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contacts = ref.watch(accountContactsProvider);
    final colors = context.colors;

    return Column(
      key: const Key('account_contacts'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRow(
          title: l10n.emailPhone,
          subtitle: switch (contacts) {
            AsyncData(:final value) when value.isEmpty => l10n.none2,
            AsyncError() => l10n.couldNotLoadThem,
            AsyncLoading() => l10n.loading,
            _ => l10n.usedResetPassword,
          },
          trailing: OutlinedButton(
            key: const Key('account_add_email'),
            onPressed: () => _addEmail(context),
            child: Text(l10n.addEmail),
          ),
        ),
        for (final contact in contacts.value ?? const <ThirdPartyIdentifier>[])
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 4),
            child: Row(
              children: [
                Icon(
                  contact.medium == ThirdPartyIdentifierMedium.email
                      ? Icons.mail_outline
                      : Icons.phone_outlined,
                  size: 16,
                  color: colors.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(contact.address, style: context.text.messageBody),
                ),
                TextButton(
                  key: Key('account_remove_${contact.address}'),
                  onPressed: () => _remove(context, contact),
                  child: Text(
                    l10n.remove,
                    style: TextStyle(color: colors.danger),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _remove(
    BuildContext context,
    ThirdPartyIdentifier contact,
  ) async {
    // The container, not [ref]: this row can be rebuilt away while the
    // request runs, and a ConsumerWidget's ref throws once it is unmounted.
    final providers = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.removeAddress),
        content: Text(l10n.addressCanNoLonger(contact.address)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await providers
          .read(clientProvider)
          .delete3pidFromAccount(contact.address, contact.medium);
      providers.invalidate(accountContactsProvider);
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.couldNotRemoveError(error))),
      );
    }
  }

  Future<void> _addEmail(BuildContext context) async {
    final providers = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final client = providers.read(clientProvider);
    final email = await promptForText(
      context,
      title: l10n.addEmail2,
      hint: 'you@example.org',
      confirmLabel: l10n.sendLink,
    );
    if (email == null || email.trim().isEmpty || !context.mounted) return;

    final secret = newClientSecret();
    final String sid;
    try {
      sid = (await client.requestTokenToRegisterEmail(
        secret,
        email.trim(),
        1,
      )).sid;
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.couldNotSendLink(error))),
      );
      return;
    }
    if (!context.mounted) return;

    final opened = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.checkInbox),
        content: Text(l10n.openLinkSentEmail(email.trim())),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('account_email_continue'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(l10n.continueLabel),
          ),
        ],
      ),
    );
    if (opened != true || !context.mounted) return;

    try {
      final done = await runWithPasswordAuth(
        context,
        client: client,
        purpose: l10n.addingEmailAddressNeeds,
        request: (auth) => client.add3PID(secret, sid, auth: auth),
      );
      if (done) {
        providers.invalidate(accountContactsProvider);
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.addedEmail(email.trim()))),
        );
      }
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.couldNotAddLink(error))),
      );
    }
  }
}

/// Deactivate account: the last row of Account › More.
class DeactivateAccountRow extends ConsumerWidget {
  const DeactivateAccountRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    return SettingsRow(
      title: l10n.deactivateAccount,
      subtitle: l10n.permanentNobodyCanSign,
      trailing: OutlinedButton(
        key: const Key('account_deactivate'),
        style: OutlinedButton.styleFrom(foregroundColor: colors.danger),
        onPressed: () => _deactivate(context, ref),
        child: Text(l10n.deactivate),
      ),
    );
  }

  Future<void> _deactivate(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final client = ref.read(clientProvider);
    // Taken now: the sign-out below must happen even if this row is gone by
    // the time the server answers, and must be of the account that was just
    // deactivated, not whichever one is live by then.
    final actions = ref.read(accountActionsProvider.notifier);
    final storageKey = ref.read(activeClientProvider).storageKey;
    final userId = client.userID;
    final erase = await showDialog<bool>(
      context: context,
      builder: (_) => DeactivateDialog(
        alsoLost: [
          if (ref.read(settingsSyncProvider).hasCopy) l10n.syncedCopyGoesToo,
          if (userId != null && leadsOthers(ref.read(prefsProvider), userId))
            l10n.leadEnds,
          if (userId != null && resetsBrowser(ref, userId))
            l10n.signOutRemovesSynced,
        ],
      ),
    );
    if (erase == null || !context.mounted) return;
    try {
      final done = await runWithPasswordAuth(
        context,
        client: client,
        purpose: l10n.deactivatingAccountNeedsPassword,
        request: (auth) => client.deactivateAccount(auth: auth, erase: erase),
      );
      if (!done) return;
      // The account no longer exists on the server; keeping its session here
      // would leave a dead account on this computer.
      if (context.mounted) Navigator.of(context).maybePop();
      await actions.signOutOther(storageKey);
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.couldNotDeactivateError(error))),
      );
    }
  }
}

/// Asks once more, and whether to erase. Pops with the erase choice, or
/// null when cancelled.
class DeactivateDialog extends StatefulWidget {
  const DeactivateDialog({super.key, this.alsoLost = const []});

  /// What else goes with this account, as sentences.
  final List<String> alsoLost;

  @override
  State<DeactivateDialog> createState() => _DeactivateDialogState();
}

class _DeactivateDialogState extends State<DeactivateDialog> {
  bool _erase = false;
  bool _understood = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget point(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('•  ', style: context.text.messageBody),
          Expanded(child: Text(text, style: context.text.messageBody)),
        ],
      ),
    );

    return AlertDialog(
      scrollable: true,
      title: Text(l10n.deactivateAccount2),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            point(l10n.leaveEveryRoomCan),
            point(l10n.userIDCannotRegistered),
            for (final text in widget.alsoLost) point(text),
            point(l10n.cannotUndone),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const Key('deactivate_erase'),
              contentPadding: EdgeInsets.zero,
              value: _erase,
              onChanged: (v) => setState(() => _erase = v ?? false),
              title: Text(l10n.alsoEraseMyMessages),
              subtitle: Text(l10n.hiddenPeopleWhoJoin),
            ),
            CheckboxListTile(
              key: const Key('deactivate_understood'),
              contentPadding: EdgeInsets.zero,
              value: _understood,
              onChanged: (v) => setState(() => _understood = v ?? false),
              title: Text(l10n.iUnderstandPermanent),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('deactivate_confirm'),
          style: FilledButton.styleFrom(backgroundColor: colors.danger),
          onPressed: _understood
              ? () => Navigator.of(context).pop(_erase)
              : null,
          child: Text(l10n.deactivate2),
        ),
      ],
    );
  }
}
