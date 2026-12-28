// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../../l10n/l10n.dart';
import '../../phone/phone_layout.dart';
import '../settings_screen.dart';
import '../../common/emoji_text.dart';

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
    final text = context.text;
    final phone = isPhoneLayout(context);

    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: phone ? 16 : 40,
        vertical: 24,
      ),
      shape: context.shapes.rounded(
        context.shapes.cardRadius,
        BorderSide(color: colors.divider),
      ),
      clipBehavior: Clip.antiAlias,
      // What AlertDialog does by itself: the dialog is announced by its title.
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: widget.title,
        child: FloatingSettingsTheme(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: phone
                  ? const EdgeInsets.all(20)
                  : const EdgeInsets.fromLTRB(28, 26, 28, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  EmojiText(
                    widget.title,
                    style: text.title.copyWith(
                      fontSize: text.sized(18),
                      fontWeight: FontWeight.w700,
                      color: colors.textHeader,
                    ),
                  ),
                  if (widget.description case final description?) ...[
                    const SizedBox(height: 4),
                    EmojiText(
                      description,
                      style: text.subtitle.copyWith(
                        fontSize: text.sized(13),
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _field(context, phone: phone),
                  if (_error case final error?) ...[
                    const SizedBox(height: 6),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: text.subtitle.copyWith(
                          fontSize: text.sized(12.5),
                          color: colors.danger,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 8,
                    overflowSpacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(l10n.cancel),
                      ),
                      FilledButton(
                        onPressed: _submit,
                        child: Text(widget.confirmLabel),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The field, with a soft ring while it has the focus. Ring and outline turn
  /// red while [_error] is showing.
  Widget _field(BuildContext context, {required bool phone}) {
    final colors = context.colors;
    final text = context.text;
    final focused = _error == null ? colors.inputBorderFocused : colors.danger;
    final resting = _error == null ? colors.inputBorder : colors.danger;
    final radius = BorderRadius.circular(context.shapes.rowRadius);
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: color),
    );

    return ListenableBuilder(
      listenable: _focus,
      builder: (context, field) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            if (_focus.hasFocus)
              BoxShadow(color: focused.withValues(alpha: 0.3), spreadRadius: 3),
          ],
        ),
        child: field,
      ),
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        autofocus: true,
        obscureText: widget.obscure,
        style: text.inputText,
        decoration: InputDecoration(
          hintText: widget.hint,
          hintStyle: text.inputText.copyWith(color: colors.textMuted),
          isDense: true,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: phone ? 13 : 9,
          ),
          border: border(resting),
          enabledBorder: border(resting),
          focusedBorder: border(focused),
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
      ),
    );
  }
}
