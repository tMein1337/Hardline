// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../hotkeys/hotkey.dart';
import '../hotkeys/hotkey_action.dart';
import '../hotkeys/hotkey_keys.dart';
import '../hotkeys/hotkeys_controller.dart';
import '../search/search_prefs.dart';

/// Every keyboard shortcut on one card: the app's own, the composer's, and
/// the system-wide ones that are bound.
///
/// Read from the same stores the Hotkeys pane writes, so a chord changed there
/// is the one shown here.
class ShortcutsOverview extends ConsumerWidget {
  const ShortcutsOverview({super.key});

  static Future<void> show(BuildContext context) => showDialog(
    context: context,
    builder: (context) => const ShortcutsOverview(),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final app = ref.watch(appHotkeysProvider);
    final system = ref.watch(hotkeysProvider);
    final mod = !kIsWeb && Platform.isMacOS ? '⌘' : l10n.ctrl;

    final sections = <(String, List<(String, String)>)>[
      (
        l10n.app,
        [
          for (final action in AppHotkey.values)
            if (app[action]!.isBound) (action.label, _chordLabel(app[action]!)),
          (l10n.switcherOpenBeside, '$mod + Enter'),
        ],
      ),
      (
        l10n.writingMessages,
        [
          (l10n.sendMessage, 'Enter'),
          (l10n.newLine, '${l10n.shift} + Enter'),
          (l10n.bold, '$mod + B'),
          (l10n.italic, '$mod + I'),
          (l10n.editLastMessage, '↑'),
          (l10n.cancelReplyOrEdit, 'Esc'),
        ],
      ),
      // No system-wide chords in a browser: see the hotkeys pane.
      if (!kIsWeb)
        (
          l10n.callsSystemWide,
          [
            for (final action in HotkeyAction.values)
              if (system[action] case final chord? when chord.isBound)
                (action.label, hotkeyLabel(chord)),
          ],
        ),
    ];

    return AlertDialog(
      key: const Key('shortcuts_overview'),
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.keyboardShortcuts, style: context.text.title),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (title, rows) in sections)
                if (rows.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 4),
                    child: Text(
                      title.toUpperCase(),
                      style: context.text.timestamp.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  for (final (label, chord) in rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(label, style: context.text.messageBody),
                          ),
                          _Keys(chord),
                        ],
                      ),
                    ),
                ],
              const SizedBox(height: 12),
              Text(l10n.changeInSettingsHotkeys, style: context.text.timestamp),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    );
  }

  /// On macOS the app chords read Command for Ctrl, so they are shown that
  /// way too.
  static String _chordLabel(Hotkey chord) {
    final label = hotkeyLabel(chord);
    if (kIsWeb || !Platform.isMacOS) return label;
    return label.replaceFirst(l10n.ctrl, '⌘');
  }
}

/// A chord as a row of key caps.
class _Keys extends StatelessWidget {
  const _Keys(this.chord);

  final String chord;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.text.timestamp.copyWith(color: colors.textMuted);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, key) in chord.split(' + ').indexed) ...[
          if (i > 0) const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              border: Border.all(color: colors.divider),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(key, style: style),
          ),
        ],
      ],
    );
  }
}
