// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Client;

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../widgets/text_prompt.dart';
import 'recovery_key_prompt.dart';
import 'encryption_setup.dart';
import 'encryption_status.dart';
import '../../../l10n/l10n.dart';
import '../../../core/platform/secret_clipboard.dart';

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

  /// One for the dialog's life, not per attempt: "Try again" must reuse it,
  /// because it remembers a recovery key a failed attempt already created.
  late final EncryptionSetup _setup = EncryptionSetup(
    client: ref.read(clientProvider),
    askPassword: () => promptForText(
      context,
      title: l10n.confirm,
      description: l10n.homeserverNeedsPasswordBefore,
      hint: l10n.password,
      confirmLabel: l10n.confirm2,
      obscure: true,
      // Sent as typed, as login sends it: a space at either end is part of it.
      trim: false,
    ),
    askRecoveryKey: () => promptForRecoveryKey(
      context,
      title: _action == RecoveryAction.change
          ? l10n.currentRecoveryKey
          : l10n.existingRecoveryKey,
      description: _action == RecoveryAction.change
          ? l10n.sessionLacksKeysEnterCurrent
          : l10n.accountHasSecretStorage,
    ),
  );

  Future<void> _start() async {
    setState(() {
      _step = _Step.running;
      _error = null;
    });
    final setup = _setup;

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
    (_Step.intro, RecoveryAction.setup) => l10n.setUpEncryption,
    (_Step.intro, RecoveryAction.change) => l10n.changeRecoveryKey,
    (_Step.intro, RecoveryAction.reset) => l10n.resetEncryption,
    (_Step.running, RecoveryAction.setup) => l10n.settingUp,
    (_Step.running, RecoveryAction.change) => l10n.changingKey,
    (_Step.running, RecoveryAction.reset) => l10n.resetting,
    (_Step.showKey, RecoveryAction.change) => l10n.saveNewRecoveryKey,
    (_Step.showKey, _) => l10n.saveRecoveryKey,
    (_Step.failed, RecoveryAction.setup) => l10n.setupFailed,
    (_Step.failed, RecoveryAction.change) => l10n.changingKeyFailed,
    (_Step.failed, RecoveryAction.reset) => l10n.resetFailed,
  };

  Widget _body(BuildContext context) {
    final colors = context.colors;

    switch (_step) {
      case _Step.intro when _action == RecoveryAction.change:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.createsNewRecoveryKey, style: context.text.messageBody),
            const SizedBox(height: 12),
            Text(l10n.nothingElseChangesSessions, style: context.text.subtitle),
          ],
        );

      case _Step.intro when _action == RecoveryAction.reset:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.onlyWhenRecoveryKey, style: context.text.messageBody),
            const SizedBox(height: 12),
            Text(l10n.otherSessionsHaveVerified, style: context.text.subtitle),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const Key('encryption_reset_understood'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _resetUnderstood,
              onChanged: (value) =>
                  setState(() => _resetUnderstood = value ?? false),
              title: Text(
                l10n.iUnderstandCannotUndone,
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
            Text(l10n.accountHasNoCross, style: context.text.messageBody),
            const SizedBox(height: 12),
            Text(l10n.settingUpCreatesSigning, style: context.text.subtitle),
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
                    ? l10n.movingKeysNewRecovery
                    : l10n.creatingKeysPublishingThem,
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
            Text(l10n.onlyTimeShownOnly, style: context.text.messageBody),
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
                  await copySecret(_recoveryKey ?? '');
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        // copySecret clears it again only on the desktop.
                        kIsWeb
                            ? l10n.recoveryKeyCopiedWeb
                            : l10n.recoveryKeyCopied,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.copy, size: 16),
                label: Text(l10n.copy),
              ),
            ),
            CheckboxListTile(
              key: const Key('encryption_key_saved'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _saved,
              onChanged: (value) => setState(() => _saved = value ?? false),
              title: Text(
                l10n.iHaveSavedSomewhere,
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
                _error ?? l10n.somethingWentWrong2,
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
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        switch (_action) {
          RecoveryAction.setup => FilledButton(
            onPressed: _start,
            child: Text(l10n.setUp),
          ),
          RecoveryAction.change => FilledButton(
            key: const Key('encryption_change_start'),
            onPressed: _start,
            child: Text(l10n.changeKey),
          ),
          RecoveryAction.reset => FilledButton(
            key: const Key('encryption_reset_start'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: _resetUnderstood ? _start : null,
            child: Text(l10n.reset),
          ),
        },
      ],
      _Step.running => const [],
      _Step.showKey => [
        FilledButton(
          // Gated on the checkbox because there is no second chance: the
          // private key it encodes is not stored anywhere we can read again.
          onPressed: _saved ? () => Navigator.of(context).pop() : null,
          child: Text(l10n.done),
        ),
      ],
      _Step.failed => [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(onPressed: _start, child: Text(l10n.tryAgain)),
      ],
    };
  }
}

/// Joins this session to cross-signing that already exists elsewhere.
///
/// Returns true when the session ends up signed.
///
/// [signingOut]: the account this is for when it is about to be signed out,
/// which need not be the one that is open. [onUnlocking] is called once a key
/// was entered.
Future<bool> unlockWithRecoveryKey(
  BuildContext context,
  WidgetRef ref, {
  Client? signingOut,
  VoidCallback? onUnlocking,
}) async {
  // Captured before the prompt: everything after it is across an async gap.
  final messenger = ScaffoldMessenger.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final Client client = signingOut ?? ref.read(clientProvider);

  final key = await promptForRecoveryKey(
    context,
    title: l10n.verifyWithRecoveryKey,
    description: l10n.unlocksKeysAndSignsSession,
    confirmLabel: l10n.verify,
  );
  if (key == null || key.isEmpty) return false;

  final setup = EncryptionSetup(
    client: client,
    // Neither is reachable from `selfSign`; it reads secret storage and signs,
    // touching no endpoint that re-authenticates.
    askPassword: () async => null,
    askRecoveryKey: () async => null,
  );

  onUnlocking?.call();
  try {
    await setup.signInWithRecoveryKey(key, fetchKeys: signingOut == null);
    container.invalidate(encryptionStatusProvider);
    messenger.showSnackBar(SnackBar(content: Text(l10n.sessionNowVerified)));
    return true;
  } catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.toString())));
    return false;
  }
}
