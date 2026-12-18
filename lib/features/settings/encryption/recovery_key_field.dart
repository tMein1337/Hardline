// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/context_card.dart';

/// Characters in a recovery key: twelve groups of four.
const kRecoveryKeyLength = 48;
const kRecoveryKeyGroup = 4;

const _boxGap = 2.0;
const _groupGap = 10.0;

/// [raw] in groups of four, the way recovery keys are written down.
String formatRecoveryKey(String raw) {
  final groups = <String>[];
  for (var i = 0; i < raw.length; i += kRecoveryKeyGroup) {
    groups.add(raw.substring(i, (i + kRecoveryKeyGroup).clamp(0, raw.length)));
  }
  return groups.join(' ');
}

/// A recovery key typed into boxes, one character each, so the whole key is
/// in view and spaces never matter: typing or pasting one just fills the
/// boxes with what is not a space. A pasted key that fills every box
/// replaces what was typed; anything shorter is added at the end.
///
/// [controller] gets the key in groups of four, ready for the SDK.
class RecoveryKeyField extends StatefulWidget {
  const RecoveryKeyField({
    super.key,
    required this.controller,
    this.onSubmit,
    this.autofocus = true,
  });

  final TextEditingController controller;
  final VoidCallback? onSubmit;
  final bool autofocus;

  @override
  State<RecoveryKeyField> createState() => _RecoveryKeyFieldState();
}

class _RecoveryKeyFieldState extends State<RecoveryKeyField> {
  final _raw = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _raw.text = widget.controller.text.replaceAll(RegExp(r'\s'), '');
    _raw.addListener(_changed);
    _focus.addListener(() => setState(() {}));
  }

  void _changed() {
    final formatted = formatRecoveryKey(_raw.text);
    if (widget.controller.text != formatted) widget.controller.text = formatted;
    // The caret always sits after the last character: the boxes have no
    // other place to show it.
    final end = TextSelection.collapsed(offset: _raw.text.length);
    if (_raw.selection != end) _raw.selection = end;
    setState(() {});
  }

  /// Ctrl+V, Shift+Insert and the right-click card all land here. The hidden
  /// field has no selection to paste into, so its own paste is off and this
  /// one works on the boxes instead.
  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final pasted = (data?.text ?? '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    if (pasted.isEmpty) return;
    final whole = pasted.length >= kRecoveryKeyLength;
    final next = whole ? pasted : _raw.text + pasted;
    _raw.text = next.substring(0, next.length.clamp(0, kRecoveryKeyLength));
    _focus.requestFocus();
  }

  void _openMenu(TapUpDetails details) {
    _focus.requestFocus();
    unawaited(
      showContextCard<void>(
        context,
        at: details.globalPosition,
        width: 220,
        builder: (context) => ContextMenuCard(
          actions: [
            CardAction(
              key: const Key('recovery_key_paste'),
              label: l10n.pasteClipboard,
              icon: Icons.content_paste,
              onTap: _paste,
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _raw.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = _raw.text;
    final focused = _focus.hasFocus;

    Widget box(int index, double width) {
      final char = index < text.length ? text[index] : '';
      final current = focused && index == text.length;
      return AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: width,
        height: 28,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: colors.inputBackground,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(5),
            side: BorderSide(
              color: current
                  ? colors.textLink
                  : char.isEmpty
                  ? colors.inputBorder
                  : colors.textMuted.withValues(alpha: 0.5),
              width: current ? 1.5 : 1,
            ),
          ),
        ),
        child: Text(
          char,
          style: TextStyle(
            fontFamily: 'Consolas',
            fontFamilyFallback: const ['Courier New', 'monospace'],
            fontSize: context.text.sized(width < 18 ? 13 : 14),
            fontWeight: FontWeight.w600,
            color: colors.textHeader,
          ),
        ),
      );
    }

    Widget group(int g, double width) => Row(
      key: Key('recovery_key_group_$g'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < kRecoveryKeyGroup; i++) ...[
          if (i > 0) const SizedBox(width: _boxGap),
          box(g * kRecoveryKeyGroup + i, width),
        ],
      ],
    );

    const groups = kRecoveryKeyLength ~/ kRecoveryKeyGroup;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _focus.requestFocus,
      onSecondaryTapUp: _openMenu,
      child: MouseRegion(
        cursor: SystemMouseCursors.text,
        child: Stack(
          children: [
            // What takes the keys. Not shown: the boxes are. Clicks go past
            // it to the detector above, so a right-click between two boxes
            // still opens the paste card.
            Positioned.fill(
              child: IgnorePointer(
                child: Opacity(
                  opacity: 0,
                  child: Actions(
                    actions: {
                      PasteTextIntent: CallbackAction<PasteTextIntent>(
                        onInvoke: (_) => _paste(),
                      ),
                    },
                    child: TextField(
                      key: const Key('recovery_key_input'),
                      controller: _raw,
                      focusNode: _focus,
                      autofocus: widget.autofocus,
                      showCursor: false,
                      enableInteractiveSelection: false,
                      autocorrect: false,
                      enableSuggestions: false,
                      inputFormatters: [
                        FilteringTextInputFormatter.deny(
                          RegExp(r'[^A-Za-z0-9]'),
                        ),
                        LengthLimitingTextInputFormatter(kRecoveryKeyLength),
                      ],
                      onSubmitted: (_) => widget.onSubmit?.call(),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        isCollapsed: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                // Two lines of six groups where the boxes stay wide enough
                // to read; three lines of four otherwise.
                double boxFor(int perRow) =>
                    ((constraints.maxWidth - (perRow - 1) * _groupGap) /
                            perRow -
                        (kRecoveryKeyGroup - 1) * _boxGap) /
                    kRecoveryKeyGroup;
                final perRow = boxFor(6) >= 15 ? 6 : 4;
                final width = boxFor(perRow).clamp(12.0, 22.0).toDouble();
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var row = 0; row < groups / perRow; row++)
                      Padding(
                        padding: EdgeInsets.only(top: row == 0 ? 0 : 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (
                              var g = row * perRow;
                              g < (row + 1) * perRow && g < groups;
                              g++
                            ) ...[
                              if (g > row * perRow)
                                const SizedBox(width: _groupGap),
                              group(g, width),
                            ],
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
