// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_actions.dart';
import '../widgets/settings_layout.dart';
import '../widgets/text_prompt.dart';
import '../widgets/uia_password_prompt.dart';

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
          title: 'Email and phone',
          subtitle: switch (contacts) {
            AsyncData(:final value) when value.isEmpty => 'None.',
            AsyncError() => 'Could not load them.',
            AsyncLoading() => 'Loading…',
            _ => 'Used to reset your password.',
          },
          trailing: OutlinedButton(
            key: const Key('account_add_email'),
            onPressed: () => _addEmail(context, ref),
            child: const Text('Add email…'),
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
                  onPressed: () => _remove(context, ref, contact),
                  child: Text('Remove', style: TextStyle(color: colors.danger)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    ThirdPartyIdentifier contact,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remove this address?'),
        content: Text(
          '${contact.address} can no longer be used to reset your password.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref
          .read(clientProvider)
          .delete3pidFromAccount(contact.address, contact.medium);
      ref.invalidate(accountContactsProvider);
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not remove it: $error')),
      );
    }
  }

  Future<void> _addEmail(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final client = ref.read(clientProvider);
    final email = await promptForText(
      context,
      title: 'Add email',
      hint: 'you@example.org',
      confirmLabel: 'Send link',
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
        SnackBar(content: Text('Could not send the link: $error')),
      );
      return;
    }
    if (!context.mounted) return;

    final opened = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => AlertDialog(
        title: const Text('Check your inbox'),
        content: Text(
          'Open the link sent to ${email.trim()}, then press Continue.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('account_email_continue'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (opened != true || !context.mounted) return;

    try {
      final done = await runWithPasswordAuth(
        context,
        client: client,
        purpose: 'Adding an email address needs your password.',
        request: (auth) => client.add3PID(secret, sid, auth: auth),
      );
      if (done) {
        ref.invalidate(accountContactsProvider);
        messenger?.showSnackBar(
          SnackBar(content: Text('Added ${email.trim()}.')),
        );
      }
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Could not add it. Was the link opened? ($error)'),
        ),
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
      title: 'Deactivate account',
      subtitle: 'Permanent. Nobody can sign in to it again.',
      trailing: OutlinedButton(
        key: const Key('account_deactivate'),
        style: OutlinedButton.styleFrom(foregroundColor: colors.danger),
        onPressed: () => _deactivate(context, ref),
        child: const Text('Deactivate…'),
      ),
    );
  }

  Future<void> _deactivate(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final client = ref.read(clientProvider);
    final erase = await showDialog<bool>(
      context: context,
      builder: (_) => const DeactivateDialog(),
    );
    if (erase == null || !context.mounted) return;
    try {
      final done = await runWithPasswordAuth(
        context,
        client: client,
        purpose: 'Deactivating your account needs your password.',
        request: (auth) => client.deactivateAccount(auth: auth, erase: erase),
      );
      if (!done || !context.mounted) return;
      Navigator.of(context).maybePop();
      await ref.read(accountActionsProvider.notifier).signOutActive();
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not deactivate it: $error')),
      );
    }
  }
}

/// Asks once more, and whether to erase. Pops with the erase choice, or
/// null when cancelled.
class DeactivateDialog extends StatefulWidget {
  const DeactivateDialog({super.key});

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
      title: const Text('Deactivate your account?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            point('You leave every room and can never sign in again.'),
            point('Your user ID cannot be registered again.'),
            point('This cannot be undone.'),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const Key('deactivate_erase'),
              contentPadding: EdgeInsets.zero,
              value: _erase,
              onChanged: (v) => setState(() => _erase = v ?? false),
              title: const Text('Also erase my messages'),
              subtitle: const Text(
                'Hidden from people who join later. Who already has them '
                'keeps them.',
              ),
            ),
            CheckboxListTile(
              key: const Key('deactivate_understood'),
              contentPadding: EdgeInsets.zero,
              value: _understood,
              onChanged: (v) => setState(() => _understood = v ?? false),
              title: const Text('I understand this is permanent'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('deactivate_confirm'),
          style: FilledButton.styleFrom(backgroundColor: colors.danger),
          onPressed: _understood
              ? () => Navigator.of(context).pop(_erase)
              : null,
          child: const Text('Deactivate'),
        ),
      ],
    );
  }
}
