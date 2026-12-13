// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../widgets/text_prompt.dart';
import 'recovery_key_prompt.dart';
import 'encryption_setup.dart';
import 'encryption_status.dart';

/// What [EncryptionSetupDialog] is asked to do. Each one ends with a new
/// recovery key on screen.
enum RecoveryAction {
  /// The account has no cross-signing yet.
  setup,

  /// Same identity and backup, new key.
  change,

  /// New identity, new backup, new key.
  reset,
}

/// Creates, re-keys or resets the account's cross-signing identity and hands
/// back the recovery key, once.
///
/// Deliberately not dismissable by tapping outside while it runs: the middle of
/// this flow uploads keys and re-authenticates, and the end of it is the only
/// moment the recovery key exists anywhere it can be read.
class EncryptionSetupDialog extends ConsumerStatefulWidget {
  const EncryptionSetupDialog({super.key, this.action = RecoveryAction.setup});

  final RecoveryAction action;

  static Future<void> show(
    BuildContext context, {
    RecoveryAction action = RecoveryAction.setup,
  }) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => EncryptionSetupDialog(action: action),
  );

  @override
  ConsumerState<EncryptionSetupDialog> createState() =>
      _EncryptionSetupDialogState();
}

enum _Step { intro, running, showKey, failed }

class _EncryptionSetupDialogState extends ConsumerState<EncryptionSetupDialog> {
  _Step _step = _Step.intro;
  String? _recoveryKey;
  String? _error;
  bool _saved = false;

  /// Reset only: ticked to say the consequences were read.
  bool _resetUnderstood = false;

  RecoveryAction get _action => widget.action;

  Future<void> _start() async {
    setState(() {
      _step = _Step.running;
      _error = null;
    });

    final setup = EncryptionSetup(
      client: ref.read(clientProvider),
      askPassword: () => promptForText(
        context,
        title: 'Confirm it is you',
        description:
            'Your homeserver needs your password before it will accept new '
            'encryption keys.',
        hint: 'Password',
        confirmLabel: 'Confirm',
        obscure: true,
      ),
      askRecoveryKey: () => promptForRecoveryKey(
        context,
        title: _action == RecoveryAction.change
            ? 'Current recovery key'
            : 'Existing recovery key',
        description: _action == RecoveryAction.change
            ? 'This session does not hold all of your encryption keys, and no '
                  'other session sent them. Enter the current recovery key to '
                  'move them to a new one. If you no longer have it, use '
                  '"Reset encryption" instead.'
            : 'This account already has secret storage. Enter its recovery '
                  'key so it can be reused instead of replaced.',
      ),
    );

    try {
      final key = await switch (_action) {
        RecoveryAction.setup => setup.createRecovery(),
        RecoveryAction.change => setup.changeRecoveryKey(),
        RecoveryAction.reset => setup.resetEncryption(),
      };
      if (!mounted) return;
      setState(() {
        _recoveryKey = key;
        _step = _Step.showKey;
      });
      ref.invalidate(encryptionStatusProvider);
    } on EncryptionSetupCancelled {
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _step = _Step.failed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      key: const Key('encryption_setup_dialog'),
      title: Text(_title, style: context.text.title),
      content: SizedBox(width: 460, child: _body(context)),
      actions: _actions(context),
    );
  }

  String get _title => switch ((_step, _action)) {
    (_Step.intro, RecoveryAction.setup) => 'Set up encryption',
    (_Step.intro, RecoveryAction.change) => 'Change recovery key',
    (_Step.intro, RecoveryAction.reset) => 'Reset encryption',
    (_Step.running, RecoveryAction.setup) => 'Setting up…',
    (_Step.running, RecoveryAction.change) => 'Changing the key…',
    (_Step.running, RecoveryAction.reset) => 'Resetting…',
    (_Step.showKey, RecoveryAction.change) => 'Save your new recovery key',
    (_Step.showKey, _) => 'Save your recovery key',
    (_Step.failed, RecoveryAction.setup) => 'Setup failed',
    (_Step.failed, RecoveryAction.change) => 'Changing the key failed',
    (_Step.failed, RecoveryAction.reset) => 'Reset failed',
  };

  Widget _body(BuildContext context) {
    final colors = context.colors;

    switch (_step) {
      case _Step.intro when _action == RecoveryAction.change:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Creates a new recovery key and moves your encryption keys to '
              'it. The current key stops working.',
              style: context.text.messageBody,
            ),
            const SizedBox(height: 12),
            Text(
              'Nothing else changes: your sessions stay verified, people who '
              'verified you stay verified, and old messages stay readable. '
              'If this session does not hold every key, you are asked for '
              'the current recovery key.',
              style: context.text.subtitle,
            ),
          ],
        );

      case _Step.intro when _action == RecoveryAction.reset:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Only for when your recovery key is lost and no signed-in '
              'session can verify this one. It replaces your encryption '
              'identity, your recovery key and your message-key backup.',
              style: context.text.messageBody,
            ),
            const SizedBox(height: 12),
            Text(
              '• Your other sessions have to be verified again.\n'
              '• People who verified you see that your identity changed and '
              'have to verify you again.\n'
              '• Messages whose keys are only in the old backup can no longer '
              'be read. Keys this session has go into the new backup.',
              style: context.text.subtitle,
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const Key('encryption_reset_understood'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _resetUnderstood,
              onChanged: (value) =>
                  setState(() => _resetUnderstood = value ?? false),
              title: Text(
                'I understand that this cannot be undone',
                style: context.text.messageBody,
              ),
            ),
          ],
        );

      case _Step.intro:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This account has no cross-signing identity yet, which is why '
              'other clients show your messages as coming from an unverified '
              'device.',
              style: context.text.messageBody,
            ),
            const SizedBox(height: 12),
            Text(
              'Setting it up creates a signing identity for your account, '
              'signs this session with it, and turns on an encrypted backup of '
              'your message keys. You will get a recovery key to store '
              'somewhere safe.',
              style: context.text.subtitle,
            ),
          ],
        );

      case _Step.running:
        return Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                _action == RecoveryAction.change
                    ? 'Moving your keys to the new recovery key. This can '
                          'take a few seconds, longer if another session is '
                          'asked for a key.'
                    : 'Creating keys and publishing them. This takes a few '
                          'seconds.',
                style: context.text.subtitle,
              ),
            ),
          ],
        );

      case _Step.showKey:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'This is the only time it is shown. It is the only way back into '
              'your encrypted history if you lose every signed-in session.',
              style: context.text.messageBody,
            ),
            const SizedBox(height: 16),
            Container(
              decoration: BoxDecoration(
                color: colors.inputBackground,
                borderRadius: BorderRadius.circular(context.metrics.rowRadius),
                border: Border.all(color: colors.inputBorder),
              ),
              padding: const EdgeInsets.all(14),
              child: SelectableText(
                key: const Key('encryption_recovery_key'),
                _recoveryKey ?? '',
                style: TextStyle(
                  fontFamily: 'Consolas',
                  fontFamilyFallback: const ['Courier New', 'monospace'],
                  fontSize: context.text.sized(15),
                  height: 1.5,
                  color: colors.textHeader,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: _recoveryKey ?? ''),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Recovery key copied')),
                  );
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy'),
              ),
            ),
            CheckboxListTile(
              key: const Key('encryption_key_saved'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _saved,
              onChanged: (value) => setState(() => _saved = value ?? false),
              title: Text(
                'I have saved it somewhere safe',
                style: context.text.messageBody,
              ),
            ),
          ],
        );

      case _Step.failed:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, color: colors.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _error ?? 'Something went wrong.',
                style: context.text.messageBody,
              ),
            ),
          ],
        );
    }
  }

  List<Widget> _actions(BuildContext context) {
    final colors = context.colors;

    return switch (_step) {
      _Step.intro => [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        switch (_action) {
          RecoveryAction.setup => FilledButton(
            onPressed: _start,
            child: const Text('Set up'),
          ),
          RecoveryAction.change => FilledButton(
            key: const Key('encryption_change_start'),
            onPressed: _start,
            child: const Text('Change key'),
          ),
          RecoveryAction.reset => FilledButton(
            key: const Key('encryption_reset_start'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: _resetUnderstood ? _start : null,
            child: const Text('Reset'),
          ),
        },
      ],
      _Step.running => const [],
      _Step.showKey => [
        FilledButton(
          // Gated on the checkbox because there is no second chance: the
          // private key it encodes is not stored anywhere we can read again.
          onPressed: _saved ? () => Navigator.of(context).pop() : null,
          child: const Text('Done'),
        ),
      ],
      _Step.failed => [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Close', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(onPressed: _start, child: const Text('Try again')),
      ],
    };
  }
}

/// Joins this session to cross-signing that already exists elsewhere.
///
/// Returns true when the session ends up signed.
Future<bool> unlockWithRecoveryKey(BuildContext context, WidgetRef ref) async {
  // Captured before the prompt: everything after it is across an async gap.
  final messenger = ScaffoldMessenger.of(context);

  final key = await promptForRecoveryKey(
    context,
    title: 'Verify with your recovery key',
    description:
        'Unlocks this account\'s encryption keys and signs this session with '
        'them, so other clients stop flagging your messages.',
    confirmLabel: 'Verify',
  );
  if (key == null || key.isEmpty) return false;

  final setup = EncryptionSetup(
    client: ref.read(clientProvider),
    // Neither is reachable from `selfSign`; it reads secret storage and signs,
    // touching no endpoint that re-authenticates.
    askPassword: () async => null,
    askRecoveryKey: () async => null,
  );

  try {
    await setup.signInWithRecoveryKey(key);
    ref.invalidate(encryptionStatusProvider);
    messenger.showSnackBar(
      const SnackBar(content: Text('This session is now verified')),
    );
    return true;
  } catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.toString())));
    return false;
  }
}
