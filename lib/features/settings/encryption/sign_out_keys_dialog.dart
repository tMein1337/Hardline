// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/key_backup.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import 'encryption_setup_dialog.dart';
import 'room_keys_card.dart';

/// Backs up the room keys of [client] that signing out would delete, and asks
/// when that fails. False: stay signed in.
Future<bool> confirmKeysBackedUp(BuildContext context, Client client) async {
  try {
    if (client.encryption == null) return true;
    final waiting = await client.database.getInboundGroupSessionsToUpload();
    if (waiting.isEmpty) return true;
  } catch (error) {
    // A store that cannot be read has no keys to save, and must not keep
    // anyone signed in.
    debugPrint('Could not look for keys to back up: $error');
    return true;
  }
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) => SignOutKeysDialog(client: client),
      ) ??
      false;
}

enum _Step { saving, failed, exported }

/// Pops true to go on signing out.
class SignOutKeysDialog extends ConsumerStatefulWidget {
  const SignOutKeysDialog({super.key, required this.client});

  final Client client;

  @override
  ConsumerState<SignOutKeysDialog> createState() => _SignOutKeysDialogState();
}

class _SignOutKeysDialogState extends ConsumerState<SignOutKeysDialog> {
  _Step _step = _Step.saving;

  /// Whether this session has the key to the backup, so that trying again
  /// can help.
  bool _backupOpen = false;

  /// What is running while the buttons are off.
  String? _busy;

  @override
  void initState() {
    super.initState();
    unawaited(_save());
  }

  Future<void> _save() async {
    setState(() => _step = _Step.saving);
    final saved = await backUpRemainingKeys(widget.client);
    final open = await widget.client.encryption?.keyManager.isCached() ?? false;
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _backupOpen = open;
      _step = _Step.failed;
    });
  }

  Future<void> _unlock() async {
    if (await unlockWithRecoveryKey(context, ref, client: widget.client) &&
        mounted) {
      await _save();
    }
  }

  Future<void> _export() async {
    final exported = await exportRoomKeysToFile(
      context,
      widget.client,
      onBusy: (message) {
        if (mounted) setState(() => _busy = message);
      },
    );
    if (exported && mounted) setState(() => _step = _Step.exported);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Without a backup on the account there is nothing to unlock.
    final canUnlock =
        !_backupOpen && (widget.client.encryption?.keyManager.enabled ?? false);
    final running = _step == _Step.saving ? l10n.backingUpKeys : _busy;
    final cancel = TextButton(
      onPressed: () => Navigator.of(context).pop(false),
      child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
    );

    if (running != null) {
      return AlertDialog(
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Flexible(child: Text(running)),
          ],
        ),
        actions: [cancel],
      );
    }

    if (_step == _Step.exported) {
      return AlertDialog(
        title: Text(l10n.keysExported),
        content: Text(l10n.importKeysAfterSigningIn),
        actions: [
          cancel,
          FilledButton(
            key: const Key('sign_out_keys_done'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.logOut),
          ),
        ],
      );
    }

    return AlertDialog(
      scrollable: true,
      title: Text(
        _backupOpen ? l10n.notAllKeysBackedUp : l10n.yourKeysNotBackedUp,
      ),
      content: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              canUnlock
                  ? '${l10n.enterRecoveryKeyFirst} ${l10n.logOutLosesMessages}'
                  : l10n.logOutLosesMessages,
            ),
            const SizedBox(height: 22),
            // The three stay together, and go above the first where a phone
            // or a long translation leaves no room beside it.
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.end,
              overflowDirection: VerticalDirection.up,
              overflowSpacing: 8,
              children: [
                TextButton(
                  key: const Key('sign_out_keys_anyway'),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(
                    l10n.logOutAnyway,
                    style: TextStyle(color: colors.danger),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    cancel,
                    if (_backupOpen || canUnlock) ...[
                      OutlinedButton(
                        key: const Key('sign_out_keys_export'),
                        onPressed: _export,
                        child: Text(l10n.exportKeys),
                      ),
                      FilledButton(
                        key: const Key('sign_out_keys_retry'),
                        onPressed: canUnlock ? _unlock : _save,
                        child: Text(
                          canUnlock
                              ? l10n.enterRecoveryKeyButton
                              : l10n.tryAgain,
                        ),
                      ),
                    ] else
                      FilledButton(
                        key: const Key('sign_out_keys_export'),
                        onPressed: _export,
                        child: Text(l10n.exportKeys),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
