// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/key_backup.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import 'encryption_setup_dialog.dart';
import 'room_keys_card.dart';

/// Backs up the room keys of an account that signing out would delete, and
/// asks when that fails. False: stay signed in.
typedef ConfirmKeys = Future<bool> Function(Client client);

/// A [ConfirmKeys] that asks in the window of [context], also when what was
/// open there is closed by then.
///
/// [gather] brings in keys kept elsewhere first: false when some could not be
/// had, null when there are none.
ConfirmKeys confirmKeysFrom(
  BuildContext context, {
  Future<bool>? Function(Client client)? gather,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return (client) async {
    while (true) {
      final gathering = gather?.call(client);
      if (gathering == null) break;
      final all = await _whileWaiting(navigator, gathering);
      if (all == null || !navigator.mounted) return false;
      if (all) break;
      final without = await _goOnWithout(navigator.context);
      if (without == null || !navigator.mounted) return false;
      if (without) break;
    }
    try {
      final waiting = await client.database.getInboundGroupSessionsToUpload();
      if (waiting.isEmpty) return true;
    } catch (error) {
      // A store that cannot be read has no keys to save, and must not keep
      // anyone signed in.
      debugPrint('Could not look for keys to back up: $error');
      return true;
    }
    if (!navigator.mounted) return false;
    return await showDialog<bool>(
          context: navigator.context,
          builder: (_) => SignOutKeysDialog(client: client),
        ) ??
        false;
  };
}

/// Shows that [work] is going on, so that nothing else is pressed meanwhile.
/// Null: cancelled.
Future<T?> _whileWaiting<T extends Object>(
  NavigatorState navigator,
  Future<T> work,
) async {
  if (!navigator.mounted) return null;
  final route = DialogRoute<void>(
    context: navigator.context,
    barrierDismissible: false,
    builder: (context) => _Waiting(
      l10n.backingUpKeys,
      onCancel: () => Navigator.of(context).pop(),
    ),
  );
  final result = await Future.any<T?>([
    navigator.push(route).then((_) => null),
    work,
  ]);
  if (result != null && route.isActive) navigator.removeRoute(route);
  return result;
}

/// Asks about keys that are only in the store of an earlier session, which
/// does not give them up. False: try again. Null: cancelled.
Future<bool?> _goOnWithout(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: Text(l10n.notAllKeysBackedUp),
    content: Text(l10n.earlierKeysStuck),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(
          l10n.cancel,
          style: TextStyle(color: context.colors.textMuted),
        ),
      ),
      TextButton(
        key: const Key('sign_out_keys_without'),
        onPressed: () => Navigator.of(context).pop(true),
        child: Text(
          l10n.logOutAnyway,
          style: TextStyle(color: context.colors.danger),
        ),
      ),
      FilledButton(
        key: const Key('sign_out_keys_again'),
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(l10n.tryAgain),
      ),
    ],
  ),
);

class _Waiting extends StatelessWidget {
  const _Waiting(this.message, {required this.onCancel});

  final String message;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => AlertDialog(
    content: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 12),
        Flexible(child: Text(message)),
      ],
    ),
    actions: [
      TextButton(
        onPressed: onCancel,
        child: Text(
          l10n.cancel,
          style: TextStyle(color: context.colors.textMuted),
        ),
      ),
    ],
  );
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

  /// Whether this dialog is still open, and not on its way out after Cancel.
  bool get _open => mounted && (ModalRoute.of(context)?.isActive ?? false);

  Future<bool> _canOpenBackup() async {
    try {
      return await widget.client.encryption?.keyManager.isCached() ?? false;
    } catch (error) {
      debugPrint('Could not look for the backup key: $error');
      return false;
    }
  }

  Future<void> _save() async {
    setState(() => _step = _Step.saving);
    final saved = await backUpRemainingKeys(widget.client);
    final backupOpen = await _canOpenBackup();
    if (!mounted || !_open) return;
    if (saved) {
      // Not a pop: something else can have opened above.
      Navigator.of(context).removeRoute(ModalRoute.of(context)!, true);
      return;
    }
    setState(() {
      _backupOpen = backupOpen;
      _step = _Step.failed;
    });
  }

  Future<void> _unlock() async {
    await unlockWithRecoveryKey(
      context,
      ref,
      signingOut: widget.client,
      onUnlocking: () {
        if (mounted) setState(() => _busy = l10n.backingUpKeys);
      },
    );
    // Also after a failure: the backup can be open although signing the
    // session did not work.
    final backupOpen = await _canOpenBackup();
    if (!_open) return;
    setState(() => _busy = null);
    if (backupOpen) await _save();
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
    // Without a backup on the account there is nothing to unlock, and the
    // recovery key is checked by way of cross-signing.
    final encryption = widget.client.encryption;
    final canUnlock =
        !_backupOpen &&
        encryption != null &&
        encryption.keyManager.enabled &&
        encryption.crossSigning.enabled;
    // Like the card on the Sessions page: a browser cannot encrypt the file.
    // And once the server ended the session, the SDK has deleted the keys.
    final canExport = !kIsWeb && widget.client.isLogged();
    final running = _step == _Step.saving ? l10n.backingUpKeys : _busy;
    final cancel = TextButton(
      onPressed: () => Navigator.of(context).pop(false),
      child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
    );

    if (running != null) {
      return _Waiting(
        running,
        onCancel: () => Navigator.of(context).pop(false),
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
                      if (canExport)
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
                    ] else if (canExport)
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
