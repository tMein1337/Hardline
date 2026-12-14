// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/app_layout.dart';
import '../../../theme/theme_context.dart';
import '../../hotkeys/hotkey.dart';
import '../../hotkeys/hotkey_action.dart';
import '../../hotkeys/hotkey_provider.dart';
import '../../hotkeys/hotkeys_controller.dart';
import '../../hotkeys/share_hotkey.dart';
import '../../overlay/overlay_prefs_controller.dart';
import '../../search/search_prefs.dart';
import '../widgets/hotkey_row.dart';
import '../widgets/settings_layout.dart';

/// Every system-wide chord on one page: the call actions and the overlay's.
///
/// Unbound call chords out of the box: see [kDefaultHotkeys] for why
/// guessing at Alt+M on somebody's behalf would take a chord away from
/// whatever already used it.
class HotkeysPane extends ConsumerWidget {
  const HotkeysPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overlayOn = ref.watch(overlayPrefsProvider).enabled;
    final target = ref.watch(shareHotkeyTargetProvider);
    if (context.shapes.floating) return _floating(context, ref, target);

    return SettingsPane(
      title: 'Hotkeys',
      description: 'Click a hotkey to record a new one. Esc clears it.',
      children: [
        if (ref.watch(layoutProvider).isFloating) ...[
          const SettingsLabel('In the app'),
          const SettingsCard(child: _AppChords()),
          const SizedBox(height: 24),
        ],
        const SettingsLabel('Calls · system-wide'),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '• Work while another program is in front\n'
                '• Do nothing outside a call',
                style: context.text.timestamp,
              ),
              const SizedBox(height: 8),
              for (final (index, action) in HotkeyAction.alwaysOn.indexed) ...[
                if (index > 0) const SettingsDivider(),
                _ChordRow(action: action),
                if (action == HotkeyAction.startScreenShare)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 160,
                          child: Text(
                            'The hotkey shares',
                            style: context.text.messageBody,
                          ),
                        ),
                        Expanded(
                          child: SettingsChoice<ShareHotkeyTarget>(
                            key: const Key('share_hotkey_target'),
                            values: ShareHotkeyTarget.values,
                            selected: target,
                            labelOf: (t) => t.label,
                            onChanged: ref
                                .read(shareHotkeyTargetProvider.notifier)
                                .set,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (target != ShareHotkeyTarget.ask)
                Text(
                  '• Opens the picker when it cannot tell'
                  '${target == ShareHotkeyTarget.focusedScreen ? ' (more than one screen)' : ''}',
                  style: context.text.timestamp,
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const SettingsLabel('Overlay · system-wide'),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                overlayOn
                    ? '• Held while the overlay is switched on'
                    : '• Not held while the overlay is off, so other programs '
                          'can use them',
                style: context.text.timestamp,
              ),
              const SizedBox(height: 8),
              const _ChordRow(
                action: HotkeyAction.overlayToggle,
                hint: 'Hides the overlay without switching it off.',
              ),
              const SettingsDivider(),
              const _ChordRow(
                action: HotkeyAction.overlayEdit,
                hint: 'Hold to drag the overlay into place.',
              ),
            ],
          ),
        ),
      ],
    );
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
      title: 'Hotkeys',
      description: 'Click a hotkey to record a new one. Esc clears it.',
      children: [
        const SettingsLabel('In the app'),
        const _AppChords(),
        const SizedBox(height: 18),
        const SettingsLabel('Calls · system-wide'),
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
                        'The hotkey shares',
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
                          ShareHotkeyTarget.ask =>
                            'Ask each time opens the picker.',
                          ShareHotkeyTarget.focusedScreen =>
                            'With more than one screen it asks.',
                          ShareHotkeyTarget.focusedWindow =>
                            'If it cannot tell the window, it asks.',
                        }, style: note),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 18),
        const SettingsLabel('Overlay · system-wide'),
        const _ChordRow(
          action: HotkeyAction.overlayToggle,
          inline: 'Only while the overlay is on',
        ),
        const _ChordRow(
          action: HotkeyAction.overlayEdit,
          inline: 'Only while the overlay is on',
        ),
      ],
    );
  }
}

/// One chord, bound through the shared registry, naming a refused or doubly
/// bound chord.
class _ChordRow extends ConsumerWidget {
  const _ChordRow({required this.action, this.hint, this.inline});

  final HotkeyAction action;
  final String? hint;
  final String? inline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bindings = ref.watch(hotkeysProvider);
    final binder = ref.watch(hotkeyBinderProvider);

    // Listened to, not read once: Windows answers after the rebuild that
    // binding the chord causes.
    return ValueListenableBuilder(
      valueListenable: binder.rejected,
      builder: (context, rejected, _) => HotkeyRow(
        key: Key('hotkey_${action.name}'),
        label: action.label,
        hint: hint,
        inline: inline,
        problem: hotkeyProblem(bindings, rejected, action),
        hotkey: bindings[action] ?? const Hotkey.none(),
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
    final floating = context.shapes.floating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, action) in AppHotkey.values.indexed) ...[
          if (index > 0 && !floating) const SettingsDivider(),
          HotkeyRow(
            key: Key('app_hotkey_${action.name}'),
            label: action.label,
            problem: [
              for (final other in AppHotkey.values)
                if (other != action &&
                    bindings[other]!.isBound &&
                    bindings[other] == bindings[action])
                  'Same as "${other.label}"',
            ].firstOrNull,
            hotkey: bindings[action]!,
            onChanged: (hotkey) =>
                ref.read(appHotkeysProvider.notifier).set(action, hotkey),
          ),
        ],
      ],
    );
  }
}
