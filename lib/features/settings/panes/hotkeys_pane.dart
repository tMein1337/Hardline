// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../hotkeys/hotkey.dart';
import '../../hotkeys/hotkey_action.dart';
import '../../hotkeys/hotkey_provider.dart';
import '../../hotkeys/hotkeys_controller.dart';
import '../../hotkeys/share_hotkey.dart';
import '../../search/search_prefs.dart';
import '../widgets/hotkey_row.dart';
import '../widgets/mouse_hotkey_clash.dart';
import '../widgets/settings_layout.dart';
import '../../../l10n/l10n.dart';

/// Every system-wide chord on one page: the call actions and the overlay's.
///
/// Unbound call chords out of the box: see [kDefaultHotkeys] for why
/// guessing at Alt+M on somebody's behalf would take a chord away from
/// whatever already used it.
class HotkeysPane extends ConsumerWidget {
  const HotkeysPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = ref.watch(shareHotkeyTargetProvider);
    return _floating(context, ref, target);
  }

  /// The design board's page: one row per chord, notes only where a row
  /// does something unexpected.
  Widget _floating(
    BuildContext context,
    WidgetRef ref,
    ShareHotkeyTarget target,
  ) {
    final colors = context.colors;
    final note = context.text.timestamp.copyWith(color: colors.textMuted);
    return SettingsPane(
      title: l10n.hotkeys,
      description: l10n.clickHotkeyRecordNew,
      children: [
        SettingsLabel(l10n.app),
        const _AppChords(),
        const SizedBox(height: 18),
        SettingsLabel(l10n.callsSystemWide),
        for (final action in HotkeyAction.alwaysOn) ...[
          _ChordRow(action: action),
          if (action == HotkeyAction.startScreenShare)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 176,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        l10n.hotkeyShares,
                        style: context.text.messageBody.copyWith(
                          color: colors.textHeader,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SettingsChoice<ShareHotkeyTarget>(
                          key: const Key('share_hotkey_target'),
                          values: ShareHotkeyTarget.values,
                          selected: target,
                          labelOf: (t) => t.label,
                          onChanged: ref
                              .read(shareHotkeyTargetProvider.notifier)
                              .set,
                        ),
                        const SizedBox(height: 4),
                        Text(switch (target) {
                          ShareHotkeyTarget.ask => l10n.askEachTimeOpens,
                          ShareHotkeyTarget.focusedScreen =>
                            l10n.moreThanOneScreen,
                          ShareHotkeyTarget.focusedWindow =>
                            l10n.ifCannotTellWindow,
                        }, style: note),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 18),
        SettingsLabel(l10n.overlaySystemWide),
        _ChordRow(
          action: HotkeyAction.overlayToggle,
          inline: l10n.onlyWhileOverlay,
        ),
        _ChordRow(
          action: HotkeyAction.overlayEdit,
          inline: l10n.onlyWhileOverlay,
        ),
      ],
    );
  }
}

/// One chord, bound through the shared registry, naming a refused or doubly
/// bound chord.
class _ChordRow extends ConsumerWidget {
  const _ChordRow({required this.action, this.inline});

  final HotkeyAction action;
  final String? inline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bindings = ref.watch(hotkeysProvider);
    final binder = ref.watch(hotkeyBinderProvider);
    final hotkey = bindings[action] ?? const Hotkey.none();
    final clash = mouseHotkeyClash(ref, MouseHotkeyKind.system, hotkey);

    // Listened to, not read once: Windows answers after the rebuild that
    // binding the chord causes.
    return ValueListenableBuilder(
      valueListenable: binder.rejected,
      builder: (context, rejected, _) => HotkeyRow(
        key: Key('hotkey_${action.name}'),
        label: action.label,
        inline: inline,
        problem: hotkeyProblem(bindings, rejected, action) ?? clash,
        hotkey: hotkey,
        onChanged: (hotkey) => ref
            .read(hotkeysProvider.notifier)
            .setBinding(action, hotkey.isBound ? hotkey : null),
      ),
    );
  }
}

/// Chords Hardline reads itself while it is in front.
class _AppChords extends ConsumerWidget {
  const _AppChords();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bindings = ref.watch(appHotkeysProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final action in AppHotkey.values) ...[
          HotkeyRow(
            key: Key('app_hotkey_${action.name}'),
            label: action.label,
            problem: [
              for (final other in AppHotkey.values)
                if (other != action &&
                    bindings[other]!.isBound &&
                    bindings[other] == bindings[action])
                  l10n.sameLabel(other.label),
              ?mouseHotkeyClash(ref, MouseHotkeyKind.app, bindings[action]!),
            ].firstOrNull,
            hotkey: bindings[action]!,
            inApp: true,
            onChanged: (hotkey) =>
                ref.read(appHotkeysProvider.notifier).set(action, hotkey),
          ),
        ],
      ],
    );
  }
}
