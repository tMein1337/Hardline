// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../../l10n/l10n.dart';

/// A one-field dialog. Returns the trimmed text, or null if cancelled.
///
/// [trim] false returns exactly what was typed — for a passphrase, where a
/// space at either end is part of it.
///
/// [validate] returns what is wrong with the text, or null if it is fine. While
/// something is wrong, confirming shows that under the field instead of closing.
///
/// The controller lives inside a [StatefulWidget] rather than beside the
/// `showDialog` call, because the returned future completes when the route is
/// popped while the field is still mounted for the exit animation — disposing
/// the controller there throws "used after being disposed" at the user.
Future<String?> promptForText(
  BuildContext context, {
  required String title,
  String? description,
  String? hint,
  String initial = '',
  String? confirmLabel,
  bool obscure = false,
  bool trim = true,
  String? Function(String text)? validate,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextPrompt(
    title: title,
    description: description,
    hint: hint,
    initial: initial,
    confirmLabel: confirmLabel ?? l10n.save,
    obscure: obscure,
    trim: trim,
    validate: validate,
  ),
);

class _TextPrompt extends StatefulWidget {
  const _TextPrompt({
    required this.title,
    required this.description,
    required this.hint,
    required this.initial,
    required this.confirmLabel,
    required this.obscure,
    required this.trim,
    required this.validate,
  });

  final String title;
  final String? description;
  final String? hint;
  final String initial;
  final String confirmLabel;
  final bool obscure;
  final bool trim;
  final String? Function(String text)? validate;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _controller = TextEditingController(text: widget.initial);
  final _focus = FocusNode();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final text = widget.trim ? _controller.text.trim() : _controller.text;
    final error = widget.validate?.call(text);
    if (error == null) {
      Navigator.of(context).pop(text);
      return;
    }
    setState(() => _error = error);
    // Enter and the button both take the focus away from the field.
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(widget.title, style: context.text.title),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.description case final text?) ...[
              Text(text, style: context.text.subtitle),
              const SizedBox(height: 16),
            ],
            TextField(
              controller: _controller,
              focusNode: _focus,
              autofocus: true,
              obscureText: widget.obscure,
              style: context.text.inputText,
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: context.text.subtitle,
                errorText: _error,
                errorMaxLines: 3,
                filled: true,
                fillColor: colors.inputBackground,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    context.metrics.rowRadius,
                  ),
                  borderSide: BorderSide(color: colors.inputBorder),
                ),
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}
