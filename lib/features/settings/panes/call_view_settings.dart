// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../voice/call_view_prefs.dart';
import '../widgets/settings_layout.dart';

/// The design's "In a call": the three switches people look for. The rest
/// of the call settings are in [InCallMoreSettings].
class InCallSettings extends ConsumerWidget {
  const InCallSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(callViewPrefsProvider);
    final notifier = ref.read(callViewPrefsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsToggleRow(
          key: const Key('call_hide_bars'),
          value: prefs.hideBars,
          title: 'Hide bars when the mouse rests',
          inline: 'only if the call can use the space',
          onChanged: (v) => notifier.update((p) => p.copyWith(hideBars: v)),
        ),
        SettingsToggleRow(
          key: const Key('call_show_cameras'),
          value: prefs.showCameras,
          title: "Show others' cameras",
          inline: 'per person: right-click in the call',
          onChanged: (v) => notifier.update((p) => p.copyWith(showCameras: v)),
        ),
        SettingsToggleRow(
          key: const Key('call_show_screens'),
          value: prefs.showScreens,
          title: "Show others' screen shares",
          inline: 'per person: right-click in the call',
          onChanged: (v) => notifier.update((p) => p.copyWith(showScreens: v)),
        ),
      ],
    );
  }
}

/// Behind "Bars, hidden video, video quality, double-click".
class InCallMoreSettings extends ConsumerWidget {
  const InCallMoreSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(callViewPrefsProvider);
    final notifier = ref.read(callViewPrefsProvider.notifier);
    final colors = context.colors;
    final text = context.text;
    final note = text.timestamp.copyWith(color: colors.textMuted, height: 1.6);

    Widget row(String label, Widget child) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 170,
            child: Text(
              label,
              style: text.messageBody.copyWith(color: colors.textHeader),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(
          'Layout',
          SettingsChoice<CallLayout>(
            key: const Key('call_layout_choice'),
            values: CallLayout.values,
            selected: prefs.layout,
            labelOf: (l) => l.label,
            onChanged: (l) => notifier.update((p) => p.copyWith(layout: l)),
          ),
        ),
        if (prefs.hideBars) ...[
          SettingsToggleRow(
            value: prefs.alwaysShowTop,
            title: 'Always show the top bar',
            onChanged: (v) =>
                notifier.update((p) => p.copyWith(alwaysShowTop: v)),
          ),
          SettingsToggleRow(
            value: prefs.alwaysShowControls,
            title: 'Always show the control bar',
            onChanged: (v) =>
                notifier.update((p) => p.copyWith(alwaysShowControls: v)),
          ),
          SettingsToggleRow(
            value: prefs.pinButtons,
            title: 'Pin buttons in the bars',
            onChanged: (v) => notifier.update((p) => p.copyWith(pinButtons: v)),
          ),
        ],
        SettingsToggleRow(
          key: const Key('call_pip_default'),
          value: prefs.pip,
          title: 'Floating video while the call is not on screen',
          inline: 'also in the control bar',
          onChanged: (v) => notifier.update((p) => p.copyWith(pip: v)),
        ),
        const SizedBox(height: 6),
        row(
          'A hidden stream shows',
          SettingsChoice<HiddenStreamDisplay>(
            values: HiddenStreamDisplay.values,
            selected: prefs.hiddenDisplay,
            labelOf: (d) => d.label,
            onChanged: (d) =>
                notifier.update((p) => p.copyWith(hiddenDisplay: d)),
          ),
        ),
        Text('• Hidden only for you, and not downloaded at all', style: note),
        const SizedBox(height: 6),
        row(
          'Receive video up to',
          SettingsChoice<ReceiveLimit>(
            key: const Key('call_receive_limit'),
            values: ReceiveLimit.values,
            selected: prefs.receiveLimit,
            accent: true,
            labelOf: (l) => l.label,
            onChanged: (l) =>
                notifier.update((p) => p.copyWith(receiveLimit: l)),
          ),
        ),
        Text(
          '• Small tiles always get less\n'
          '• Per person in the tile\'s right-click menu',
          style: note,
        ),
        const SizedBox(height: 6),
        SettingsToggleRow(
          key: const Key('call_send_screen_layers'),
          value: prefs.sendScreenLayers,
          title: 'Send my screen in lower qualities too',
          subtitle:
              'Lets others pick 720p or 360p. More upload, only while '
              'someone watches that quality. Applies to the next share.',
          onChanged: (v) =>
              notifier.update((p) => p.copyWith(sendScreenLayers: v)),
        ),
        const SizedBox(height: 6),
        row(
          'Double-click time',
          Row(
            children: [
              Expanded(
                child: Slider(
                  key: const Key('call_double_click'),
                  value: prefs.doubleClickMs.toDouble(),
                  min: CallViewPrefs.minDoubleClickMs.toDouble(),
                  max: CallViewPrefs.maxDoubleClickMs.toDouble(),
                  divisions:
                      (CallViewPrefs.maxDoubleClickMs -
                          CallViewPrefs.minDoubleClickMs) ~/
                      10,
                  onChanged: (v) => notifier.update(
                    (p) => p.copyWith(doubleClickMs: v.round()),
                  ),
                ),
              ),
              SizedBox(
                width: 64,
                child: Text(
                  '${prefs.doubleClickMs} ms',
                  style: text.messageBody.copyWith(color: colors.textMuted),
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
        ),
        Text(
          '• A double click on a tile opens it full screen\n'
          '• A single click never waits for it',
          style: note,
        ),
      ],
    );
  }
}
