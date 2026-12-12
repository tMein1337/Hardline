// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../voice/call_view_prefs.dart';
import '../widgets/settings_layout.dart';

/// How the call looks: layout, bars, the floating video, double clicks.
class CallViewSettings extends ConsumerWidget {
  const CallViewSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(callViewPrefsProvider);
    final notifier = ref.read(callViewPrefsProvider.notifier);
    final text = context.text;

    Widget row(String label, Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          SizedBox(width: 170, child: Text(label, style: text.messageBody)),
          Expanded(child: child),
        ],
      ),
    );

    return SettingsCard(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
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
          const SettingsDivider(),
          SettingsSwitchTile(
            key: const Key('call_hide_bars'),
            value: prefs.hideBars,
            title: 'Hide the bars while the mouse rests',
            subtitle: '• Only when the tiles can use the room',
            onChanged: (v) => notifier.update((p) => p.copyWith(hideBars: v)),
          ),
          if (prefs.hideBars) ...[
            SettingsSwitchTile(
              value: prefs.alwaysShowTop,
              title: 'Always show the top bar',
              onChanged: (v) =>
                  notifier.update((p) => p.copyWith(alwaysShowTop: v)),
            ),
            SettingsSwitchTile(
              value: prefs.alwaysShowControls,
              title: 'Always show the control bar',
              onChanged: (v) =>
                  notifier.update((p) => p.copyWith(alwaysShowControls: v)),
            ),
            SettingsSwitchTile(
              value: prefs.pinButtons,
              title: 'Pin buttons in the bars',
              onChanged: (v) =>
                  notifier.update((p) => p.copyWith(pinButtons: v)),
            ),
          ],
          const SettingsDivider(),
          SettingsSwitchTile(
            key: const Key('call_pip_default'),
            value: prefs.pip,
            title: 'Floating video while the call is not on screen',
            subtitle: '• Also in the control bar, for one call',
            onChanged: (v) => notifier.update((p) => p.copyWith(pip: v)),
          ),
          const SettingsDivider(),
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
                    style: text.timestamp,
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(
              '• A double click on a tile opens it full screen\n'
              '• A single click never waits for it',
              style: text.timestamp,
            ),
          ),
        ],
      ),
    );
  }
}

/// What this computer receives from the others.
class ReceiveVideoSettings extends ConsumerWidget {
  const ReceiveVideoSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(callViewPrefsProvider);
    final notifier = ref.read(callViewPrefsProvider.notifier);
    final text = context.text;

    return SettingsCard(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 170,
                  child: Text('Receive video up to', style: text.messageBody),
                ),
                Expanded(
                  child: SettingsChoice<ReceiveLimit>(
                    key: const Key('call_receive_limit'),
                    values: ReceiveLimit.values,
                    selected: prefs.receiveLimit,
                    labelOf: (l) => l.label,
                    onChanged: (l) =>
                        notifier.update((p) => p.copyWith(receiveLimit: l)),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Text(
              '• Small tiles always get less\n'
              '• Per person in the tile\'s right-click menu',
              style: text.timestamp,
            ),
          ),
          const SettingsDivider(),
          SettingsSwitchTile(
            key: const Key('call_send_screen_layers'),
            value: prefs.sendScreenLayers,
            title: 'Send my screen in lower qualities too',
            onChanged: (v) =>
                notifier.update((p) => p.copyWith(sendScreenLayers: v)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Text(
              '• Lets others pick 720p or 360p\n'
              '• More upload, only while someone watches that quality\n'
              '• Applies to the next share',
              style: text.timestamp,
            ),
          ),
          const SettingsDivider(),
          SettingsSwitchTile(
            key: const Key('call_show_cameras'),
            value: prefs.showCameras,
            title: "Show others' cameras",
            onChanged: (v) =>
                notifier.update((p) => p.copyWith(showCameras: v)),
          ),
          SettingsSwitchTile(
            key: const Key('call_show_screens'),
            value: prefs.showScreens,
            title: "Show others' screen shares",
            onChanged: (v) =>
                notifier.update((p) => p.copyWith(showScreens: v)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 170,
                  child: Text('A hidden stream shows', style: text.messageBody),
                ),
                Expanded(
                  child: SettingsChoice<HiddenStreamDisplay>(
                    values: HiddenStreamDisplay.values,
                    selected: prefs.hiddenDisplay,
                    labelOf: (d) => d.label,
                    onChanged: (d) =>
                        notifier.update((p) => p.copyWith(hiddenDisplay: d)),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(
              '• Hidden only for you, and not downloaded at all',
              style: text.timestamp,
            ),
          ),
        ],
      ),
    );
  }
}
