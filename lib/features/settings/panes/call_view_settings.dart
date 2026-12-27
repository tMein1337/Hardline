// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../voice/call_view_prefs.dart';
import '../../voice/stream_bandwidth.dart';
import '../widgets/call_layout_tiles.dart';
import '../widgets/settings_layout.dart';
import '../../../l10n/l10n.dart';

/// The design's "In a call": the three switches people look for. The rest
/// of the call settings are in [InCallMoreSettings].
class InCallSettings extends ConsumerWidget {
  const InCallSettings({super.key, this.camerasOnly = false});

  /// Only "Show others' cameras": the phone's call view has no bars to hide,
  /// and its page keeps to the one switch people look for there.
  final bool camerasOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(callViewPrefsProvider);
    final notifier = ref.read(callViewPrefsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!camerasOnly)
          SettingsToggleRow(
            key: const Key('call_hide_bars'),
            value: prefs.hideBars,
            title: l10n.hideBarsWhenMouse,
            inline: l10n.onlyIfCallCan,
            onChanged: (v) => notifier.update((p) => p.copyWith(hideBars: v)),
          ),
        SettingsToggleRow(
          key: const Key('call_show_cameras'),
          value: prefs.showCameras,
          title: l10n.showOthersCameras,
          inline: l10n.perPersonRightClick,
          onChanged: (v) => notifier.update((p) => p.copyWith(showCameras: v)),
        ),
        if (!camerasOnly)
          SettingsToggleRow(
            key: const Key('call_show_screens'),
            value: prefs.showScreens,
            title: l10n.showOthersScreenShares,
            inline: l10n.perPersonRightClick,
            onChanged: (v) =>
                notifier.update((p) => p.copyWith(showScreens: v)),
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

    Widget figure(Key key, String label, int kbps) => Row(
      key: key,
      children: [
        Expanded(child: Text(label, style: note)),
        Text(
          l10n.mbpsUpTo(formatMbps(kbps)),
          style: note.copyWith(color: colors.textPrimary),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.layout,
          style: text.messageBody.copyWith(color: colors.textHeader),
        ),
        const SizedBox(height: 10),
        CallLayoutTiles(
          key: const Key('call_layout_choice'),
          selected: prefs.layout,
          onChanged: (l) => notifier.update((p) => p.copyWith(layout: l)),
        ),
        const SizedBox(height: 10),
        if (prefs.hideBars) ...[
          SettingsToggleRow(
            value: prefs.alwaysShowTop,
            title: l10n.alwaysShowTopBar,
            onChanged: (v) =>
                notifier.update((p) => p.copyWith(alwaysShowTop: v)),
          ),
          SettingsToggleRow(
            value: prefs.alwaysShowControls,
            title: l10n.alwaysShowControlBar,
            onChanged: (v) =>
                notifier.update((p) => p.copyWith(alwaysShowControls: v)),
          ),
          SettingsToggleRow(
            value: prefs.pinButtons,
            title: l10n.pinButtonsBars,
            onChanged: (v) => notifier.update((p) => p.copyWith(pinButtons: v)),
          ),
        ],
        SettingsToggleRow(
          key: const Key('call_pip_default'),
          value: prefs.pip,
          title: l10n.floatingVideoWhileCall,
          inline: l10n.alsoControlBar,
          onChanged: (v) => notifier.update((p) => p.copyWith(pip: v)),
        ),
        const SizedBox(height: 6),
        row(
          l10n.hiddenStreamShows,
          SettingsChoice<HiddenStreamDisplay>(
            values: HiddenStreamDisplay.values,
            selected: prefs.hiddenDisplay,
            labelOf: (d) => d.label,
            onChanged: (d) =>
                notifier.update((p) => p.copyWith(hiddenDisplay: d)),
          ),
        ),
        Text(l10n.hiddenOnlyNotDownloaded, style: note),
        const SizedBox(height: 6),
        row(
          l10n.receiveVideoUp,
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
        row(
          l10n.frameRateUpTo,
          SettingsChoice<ReceiveFps>(
            key: const Key('call_receive_fps'),
            values: ReceiveFps.values,
            selected: prefs.receiveFps,
            accent: true,
            labelOf: (f) => f.label,
            onChanged: (f) => notifier.update((p) => p.copyWith(receiveFps: f)),
          ),
        ),
        figure(
          const Key('call_expected_bandwidth'),
          l10n.bandwidthPerStream,
          expectedKbpsOfAny(prefs.receiveLimit, prefs.receiveFps),
        ),
        Text(l10n.smallTilesAlwaysGet, style: note),
        const SizedBox(height: 6),
        row(
          l10n.sendMyScreenWith,
          SettingsChoice<ScreenShareFps>(
            key: const Key('call_screen_share_fps'),
            values: ScreenShareFps.values,
            selected: prefs.screenShareFps,
            accent: true,
            labelOf: (f) => f.label,
            onChanged: (f) =>
                notifier.update((p) => p.copyWith(screenShareFps: f)),
          ),
        ),
        figure(
          const Key('call_expected_upload'),
          l10n.uploadPerShare,
          uploadKbps(prefs.screenShareFps, layers: prefs.sendScreenLayers),
        ),
        Text(l10n.moreFramesCostMore, style: note),
        const SizedBox(height: 6),
        SettingsToggleRow(
          key: const Key('call_send_screen_layers'),
          value: prefs.sendScreenLayers,
          title: l10n.sendMyScreenLower,
          subtitle: l10n.letsOthersPickLower,
          onChanged: (v) =>
              notifier.update((p) => p.copyWith(sendScreenLayers: v)),
        ),
        const SizedBox(height: 6),
        row(
          l10n.doubleClickTime,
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
        Text(l10n.doubleClickTileOpens, style: note),
      ],
    );
  }
}
