// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import 'recovery_key_field.dart';
import '../../../l10n/l10n.dart';

/// Asks for the recovery key in a dialog, typed into [RecoveryKeyField]'s
/// boxes. "Use a passphrase instead" swaps in a plain, hidden field for
/// accounts whose secret storage has a passphrase; the SDK takes either.
///
/// Returns the key in groups of four (or the passphrase as typed, trimmed),
/// or null if cancelled.
Future<String?> promptForRecoveryKey(
  BuildContext context, {
  required String title,
  String? description,
  String? confirmLabel,
}) => showDialog<String>(
  context: context,
  builder: (_) => _RecoveryKeyPrompt(
    title: title,
    description: description,
    confirmLabel: confirmLabel ?? l10n.unlock,
  ),
);

class _RecoveryKeyPrompt extends StatefulWidget {
  const _RecoveryKeyPrompt({
    required this.title,
    required this.description,
    required this.confirmLabel,
  });

  final String title;
  final String? description;
  final String confirmLabel;

  @override
  State<_RecoveryKeyPrompt> createState() => _RecoveryKeyPromptState();
}

class _RecoveryKeyPromptState extends State<_RecoveryKeyPrompt> {
  // Lives in the state, not beside `showDialog`: the route's future completes
  // while the dialog is still mounted for its exit animation.
  final _controller = TextEditingController();
  bool _passphrase = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _ready => _controller.text.trim().isNotEmpty;

  void _submit() {
    if (!_ready) return;
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return AlertDialog(
      key: const Key('recovery_key_prompt'),
      backgroundColor: colors.floatingSurface,
      title: Text(widget.title, style: context.text.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.description case final text?) ...[
              Text(text, style: context.text.subtitle),
              const SizedBox(height: 16),
            ],
            if (_passphrase)
              TextField(
                key: const Key('recovery_key_passphrase'),
                controller: _controller,
                autofocus: true,
                obscureText: true,
                style: context.text.inputText,
                decoration: InputDecoration(
                  hintText: l10n.passphrase,
                  hintStyle: context.text.subtitle,
                  filled: true,
                  fillColor: colors.inputBackground,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(
                      context.metrics.rowRadius,
                    ),
                    borderSide: BorderSide(color: colors.inputBorder),
                  ),
                ),
                onSubmitted: (_) => _submit(),
              )
            else
              RecoveryKeyField(controller: _controller, onSubmit: _submit),
            const SizedBox(height: 12),
            Center(
              child: Hoverable(
                key: const Key('recovery_key_kind'),
                onTap: () => setState(() {
                  _controller.clear();
                  _passphrase = !_passphrase;
                }),
                builder: (context, hovered) => Text(
                  _passphrase
                      ? l10n.useRecoveryKeyInstead
                      : l10n.usePassphraseInstead,
                  style: context.text.timestamp.copyWith(
                    color: hovered ? colors.textHeader : colors.textMuted,
                    decoration: hovered ? TextDecoration.underline : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: const Key('recovery_key_confirm'),
          onPressed: _ready ? _submit : null,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
