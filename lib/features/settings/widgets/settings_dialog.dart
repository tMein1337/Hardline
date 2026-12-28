// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../phone/phone_layout.dart';
import '../settings_screen.dart' show FloatingSettingsTheme;
import '../../common/emoji_text.dart';

/// A small dialog in the look of the settings: a title, a body that scrolls
/// when the window is too low for it, and the buttons at the bottom right.
class SettingsDialog extends StatelessWidget {
  const SettingsDialog({
    super.key,
    this.title,
    this.header,
    this.trailing,
    required this.children,
    this.actions = const [],
    this.status,
    this.width = 390,
    this.scrolls = true,
  }) : assert(title != null || header != null);

  final String? title;

  /// In place of [title], for a dialog headed by more than words.
  final Widget? header;

  /// Beside the title, at the far end.
  final Widget? trailing;

  final List<Widget> children;
  final List<Widget> actions;

  /// How the last change went, kept in view below what scrolls.
  final Widget? status;

  final double width;

  /// Off when one of [children] is a list that scrolls by itself. That one
  /// has to be [Flexible].
  final bool scrolls;

  static const _gap = 14.0;

  @override
  Widget build(BuildContext context) {
    final phone = isPhoneLayout(context);
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: _gap,
      children: children,
    );
    final side = phone ? 20.0 : 26.0;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: phone ? 16 : 40,
        vertical: 24,
      ),
      clipBehavior: Clip.antiAlias,
      child: FloatingSettingsTheme(
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(side, phone ? 20 : 24, side, 0),
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child:
                          header ??
                          Text(
                            title!,
                            style: context.text.title.copyWith(
                              fontSize: context.text.sized(18),
                              fontWeight: FontWeight.w700,
                              color: context.colors.textHeader,
                            ),
                          ),
                    ),
                    ?trailing,
                  ],
                ),
              ),
              Flexible(
                child: scrolls
                    ? SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(side, _gap, side, 0),
                        child: body,
                      )
                    : Padding(
                        padding: EdgeInsets.fromLTRB(side, _gap, side, 0),
                        child: body,
                      ),
              ),
              if (status case final status?)
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 12, side, 0),
                  child: status,
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(side, 18, side, 20),
                child: actions.isEmpty
                    ? null
                    : OverflowBar(
                        alignment: MainAxisAlignment.end,
                        overflowAlignment: OverflowBarAlignment.end,
                        spacing: 8,
                        overflowSpacing: 8,
                        children: actions,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The filled red button of a dialog that takes something away.
ButtonStyle dangerButtonStyle(BuildContext context) {
  final danger = context.colors.danger;
  final foreground =
      ThemeData.estimateBrightnessForColor(danger) == Brightness.dark
      ? Colors.white
      : const Color(0xFF0A0A0B);
  return ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? context.colors.textHeader.withValues(alpha: 0.08)
          : states.contains(WidgetState.hovered)
          ? Color.alphaBlend(Colors.white.withValues(alpha: 0.1), danger)
          : danger,
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? context.colors.textMuted
          : foreground,
    ),
  );
}

/// The plain text of a [SettingsDialog].
class SettingsDialogText extends StatelessWidget {
  const SettingsDialogText(this.text, {super.key, this.small = false});

  final String text;
  final bool small;

  @override
  Widget build(BuildContext context) => EmojiText(
    text,
    style: context.text.messageBody.copyWith(
      fontSize: context.text.sized(small ? 13 : 14),
      height: 1.5,
      color: context.colors.textMuted,
    ),
  );
}

/// The grey line under a setting's title.
TextStyle settingsNoteStyle(BuildContext context) =>
    context.text.subtitle.copyWith(
      fontSize: context.text.sized(12),
      color: context.colors.textMuted,
    );

/// A text field with its label above it.
class SettingsField extends StatelessWidget {
  const SettingsField({
    super.key,
    required this.label,
    required this.controller,
    this.fieldKey,
    this.hint,
    this.enabled = true,
    this.autofocus = false,
    this.lines = 1,
    this.onChanged,
    this.onSubmitted,
  });

  final Key? fieldKey;
  final String label;
  final String? hint;
  final TextEditingController controller;
  final bool enabled;
  final bool autofocus;
  final int lines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        label,
        style: context.text.subtitle.copyWith(
          fontSize: context.text.sized(12.5),
          fontWeight: FontWeight.w600,
          color: context.colors.textMuted,
        ),
      ),
      const SizedBox(height: 6),
      TextField(
        key: fieldKey,
        controller: controller,
        enabled: enabled,
        autofocus: autofocus,
        minLines: lines,
        maxLines: lines,
        style: context.text.inputText,
        decoration: settingsFieldDecoration(context, hint: hint),
        onChanged: onChanged,
        onSubmitted: onSubmitted,
      ),
    ],
  );
}

InputDecoration settingsFieldDecoration(BuildContext context, {String? hint}) =>
    InputDecoration(
      hintText: hint,
      hintStyle: context.text.inputText.copyWith(
        color: context.colors.textMuted,
      ),
      isDense: true,
      contentPadding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: isPhoneLayout(context) ? 13 : 9,
      ),
    );

/// A title, a short line under it, and what can be done about it on the right.
class SettingsActionRow extends StatelessWidget {
  const SettingsActionRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 40),
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                EmojiText(
                  title,
                  style: context.text.messageBody.copyWith(
                    color: context.colors.textHeader,
                  ),
                ),
                if (subtitle case final line?)
                  EmojiText(line, style: settingsNoteStyle(context)),
              ],
            ),
          ),
          if (trailing case final widget?) ...[
            const SizedBox(width: 12),
            // Never so wide that the title has no room: on a small screen or
            // with large text the control wraps instead.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * 0.65,
              ),
              child: widget,
            ),
          ],
        ],
      ),
    ),
  );
}

/// A choice where every option says what it means: one under the other, with
/// a line of explanation each.
class SettingsRadioList<T> extends StatelessWidget {
  const SettingsRadioList({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.detailOf,
    required this.onChanged,
  });

  final List<T> values;

  /// Null when what is set is none of [values].
  final T? selected;
  final String Function(T) labelOf;
  final String Function(T) detailOf;

  /// Null while it cannot be changed.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ClipPath(
      clipper: ShapeBorderClipper(shape: context.shapes.rounded(14)),
      child: ColoredBox(
        color: colors.textHeader.withValues(alpha: 0.04),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final value in values)
              Semantics(
                inMutuallyExclusiveGroup: true,
                checked: value == selected,
                child: Hoverable(
                  focusable: true,
                  onTap: onChanged == null ? null : () => onChanged!(value),
                  builder: (context, hovered) =>
                      _option(context, value, hovered && onChanged != null),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _option(BuildContext context, T value, bool hovered) {
    final colors = context.colors;
    final on = value == selected;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      color: colors.textHeader.withValues(
        alpha: on
            ? 0.07
            : hovered
            ? 0.05
            : 0,
      ),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.inputBackgroundAlt,
              border: Border.all(
                color: on ? colors.textHeader : colors.textMuted,
                width: on ? 5 : 2,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  labelOf(value),
                  style: context.text.messageBody.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colors.textHeader,
                  ),
                ),
                Text(detailOf(value), style: settingsNoteStyle(context)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A heading with what belongs under it.
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          title.toUpperCase(),
          style: context.text.fieldLabel.copyWith(
            fontSize: context.text.sized(12),
            fontWeight: FontWeight.w600,
            letterSpacing: 0.72,
            color: context.colors.textMuted,
          ),
        ),
      ),
      ...children,
    ],
  );
}

/// What something is set to, where it cannot be changed.
class SettingsValue extends StatelessWidget {
  const SettingsValue(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => EmojiText(
    text,
    style: context.text.messageBody.copyWith(color: context.colors.textMuted),
  );
}

/// Readable on a fill in [AppPalette.switchOn]: a tick, a chosen chip.
Color onSwitchColor(BuildContext context) =>
    ThemeData.estimateBrightnessForColor(context.colors.switchOn) ==
        Brightness.dark
    ? Colors.white
    : const Color(0xFF131316);
