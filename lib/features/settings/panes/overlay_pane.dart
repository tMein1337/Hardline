// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../overlay/overlay_channel.dart';
import '../../overlay/overlay_layout.dart';
import '../../overlay/overlay_prefs_controller.dart';
import '../../overlay/overlay_prefs_state.dart';
import '../../overlay/overlay_provider.dart';
import '../../../core/util/initials.dart';
import '../../overlay/overlay_wire.dart';
import '../../overlay/widgets/overlay_hud.dart';
import '../widgets/settings_layout.dart';
import '../widgets/settings_menu_button.dart';
import '../../../l10n/l10n.dart';

part 'overlay_floating.dart';

/// The always-on-top call overlay: whether it runs, where, and what it looks
/// like over each game.
///
/// The layout list is the part worth reading twice. A layout is a *named* thing
/// with executables pointed at it, not a property of one game — so a new game
/// can be handed a HUD that already exists instead of having one built for it,
/// and editing that HUD changes it everywhere at once.
class OverlayPane extends ConsumerWidget {
  const OverlayPane({super.key});

  /// Lets a widget test show the page off Windows. The channel itself still
  /// does nothing there.
  @visibleForTesting
  static bool debugAssumeSupported = false;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!OverlayChannel.isSupported && !debugAssumeSupported) {
      return const _Unsupported();
    }
    return const _FloatingOverlay();
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported();

  @override
  Widget build(BuildContext context) {
    return SettingsPane(
      title: l10n.overlay,
      description: l10n.showsWhoTalkingTop,
      children: [
        Text(
          l10n.windowsOnlyNow,
          style: context.text.timestamp.copyWith(
            color: context.colors.textMuted,
            height: 1.6,
          ),
        ),
      ],
    );
  }
}

class _MonitorPicker extends ConsumerStatefulWidget {
  const _MonitorPicker({required this.prefs});

  final OverlayPrefsState prefs;

  @override
  ConsumerState<_MonitorPicker> createState() => _MonitorPickerState();
}

class _MonitorPickerState extends ConsumerState<_MonitorPicker> {
  List<OverlayMonitor> _monitors = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final monitors = await ref
        .read(overlayControllerProvider)
        .channel
        .listMonitors();
    if (mounted) setState(() => _monitors = monitors);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final notifier = ref.read(overlayPrefsProvider.notifier);

    // An empty id is a real choice, not a missing one: it means "wherever the
    // primary monitor is", which survives being unplugged and replugged in a
    // different port.
    final labels = {
      '': l10n.primaryMonitor,
      for (final monitor in _monitors)
        if (!monitor.primary) monitor.id: monitor.label,
    };
    final selected = labels.containsKey(widget.prefs.monitorId)
        ? widget.prefs.monitorId
        : '';

    return Row(
      children: [
        Icon(Icons.monitor, size: 16, color: colors.textFaint),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            l10n.monitor,
            style: context.text.subtitle.copyWith(color: colors.textPrimary),
          ),
        ),
        const SizedBox(width: 16),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: SettingsMenuButton<String>(
            key: const Key('settings_overlay_monitor'),
            menuWidth: 260,
            values: labels.keys.toList(),
            selected: selected,
            labelOf: (id) => labels[id]!,
            onChanged: notifier.setMonitor,
          ),
        ),
      ],
    );
  }
}

/// Puts the overlay into the mode where it can be dragged into place.
///
/// The chord does the same from inside a game. This is the way in where there
/// is no chord: none bound yet, or Wayland, which has no global chords.
///
/// Moves the layout in whose row it sits, not whichever the program in front
/// uses — with the settings open, that would be Hardline's own.
class _MoveOverlayButton extends ConsumerWidget {
  const _MoveOverlayButton({required this.layoutId});

  final String layoutId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onPressed =
        ref.watch(overlayPrefsProvider).enabled &&
            ref.watch(overlayUnavailableProvider).value == null
        ? () => ref
              .read(overlayControllerProvider)
              .setEditing(true, layoutId: layoutId)
        : null;
    final key = Key('overlay_move_$layoutId');
    return TextButton(
      key: key,
      style: _compactButton(context),
      onPressed: onPressed,
      child: Text(l10n.moveOverlay),
    );
  }
}

/// Says so, above everything else, when this desktop cannot show the overlay.
///
/// Every setting below still works and is kept: the same preferences are
/// used on the next desktop that can.
class _UnavailableNotice extends ConsumerWidget {
  const _UnavailableNotice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reason = ref.watch(overlayUnavailableProvider).value;
    if (reason == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SettingsCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, size: 16, color: context.colors.warning),
            const SizedBox(width: 10),
            Expanded(
              child: Text(switch (reason) {
                OverlayUnavailable.noLayerShell => l10n.overlayNeedsLayerShell,
                OverlayUnavailable.noCompositing =>
                  l10n.overlayNeedsCompositing,
              }, style: context.text.subtitle),
            ),
          ],
        ),
      ),
    );
  }
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
    required this.onChanged,
    required this.onCommit,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String Function(double value) format;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onCommit;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Row(
      children: [
        SizedBox(
          width: 150,
          child: Text(
            label,
            style: context.text.subtitle.copyWith(color: colors.textPrimary),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            // The floating settings theme brings its own, neutral slider.
            activeColor: null,
            inactiveColor: null,
            // Live while dragging, written on release: a continuous gesture
            // emits far faster than a write is worth, and only the last value
            // is a decision. The same split the volume sliders use.
            onChanged: onChanged,
            onChangeEnd: onCommit,
          ),
        ),
        SizedBox(
          width: 70,
          child: Text(
            format(value),
            style: context.text.timestamp,
            textAlign: TextAlign.right,
          ),
        ),
      ],
    );
  }
}

/// How long the HUD stays up after the last person stops talking.
///
/// The slider is logarithmic, and it has to be: the range runs from a tenth of
/// a second to an hour, which is four decades. Linear, everything under a
/// minute would live in the first pixel.
class _LingerCard extends ConsumerWidget {
  const _LingerCard({required this.linger});

  final Duration linger;

  /// Position on the slider, 0..1, for a duration.
  static double _positionOf(Duration value) {
    final min = math.log(kMinOverlayLinger.inMilliseconds.toDouble());
    final max = math.log(kMaxOverlayLinger.inMilliseconds.toDouble());
    final here = math.log(
      value.inMilliseconds
          .clamp(
            kMinOverlayLinger.inMilliseconds,
            kMaxOverlayLinger.inMilliseconds,
          )
          .toDouble(),
    );
    return ((here - min) / (max - min)).clamp(0.0, 1.0);
  }

  /// The inverse, rounded to something a person would have chosen.
  static Duration _durationAt(double position) {
    final min = math.log(kMinOverlayLinger.inMilliseconds.toDouble());
    final max = math.log(kMaxOverlayLinger.inMilliseconds.toDouble());
    final ms = math.exp(min + (max - min) * position.clamp(0.0, 1.0));

    // Snapped so the readout says "5 s" rather than "4.87 s". The step grows
    // with the value, which is what makes the whole range usable from one
    // slider.
    final rounded = switch (ms) {
      < 1000 => (ms / 100).round() * 100,
      < 10000 => (ms / 500).round() * 500,
      < 60000 => (ms / 1000).round() * 1000,
      < 600000 => (ms / 15000).round() * 15000,
      _ => (ms / 60000).round() * 60000,
    };

    return Duration(
      milliseconds: rounded.clamp(
        kMinOverlayLinger.inMilliseconds,
        kMaxOverlayLinger.inMilliseconds,
      ),
    );
  }

  static String _format(Duration value) {
    if (value.inMilliseconds < 1000) return '${value.inMilliseconds} ms';
    if (value.inSeconds < 60) {
      final seconds = value.inMilliseconds / 1000;
      return seconds == seconds.roundToDouble()
          ? '${seconds.round()} s'
          : '${seconds.toStringAsFixed(1)} s';
    }
    if (value.inMinutes < 60) return '${value.inMinutes} min';
    return '1 hour';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(overlayPrefsProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRow(
          title: l10n.stayUp,
          subtitle: l10n.afterLastPersonStops(_format(linger)),
          hint: l10n.overlayFadesWholeRather,
        ),
        Slider(
          value: _positionOf(linger),
          label: _format(linger),
          // Dragging redraws live; only the release is written to disk.
          onChanged: (value) =>
              notifier.setLinger(_durationAt(value), commit: false),
          onChangeEnd: (value) => notifier.setLinger(_durationAt(value)),
        ),
        Row(
          children: [
            Text(_format(kMinOverlayLinger), style: context.text.timestamp),
            const Spacer(),
            if (linger != kDefaultOverlayLinger)
              TextButton(
                onPressed: () => notifier.setLinger(kDefaultOverlayLinger),
                child: Text(l10n.reset),
              ),
            const Spacer(),
            Text(_format(kMaxOverlayLinger), style: context.text.timestamp),
          ],
        ),
      ],
    );
  }
}

/// Which video replaces avatars, and how large it is. One widget for both
/// designs' layout editors.
class _VideoSettings extends StatelessWidget {
  const _VideoSettings({required this.layout, required this.onChanged});

  final OverlayLayout layout;
  final void Function(OverlayLayout layout, {bool write}) onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsToggleRow(
          key: const Key('overlay_show_cameras'),
          value: layout.showCameras,
          title: l10n.overlayShowCameras,
          subtitle: l10n.videoInsteadOfAvatar,
          onChanged: (value) => onChanged(layout.copyWith(showCameras: value)),
        ),
        SettingsToggleRow(
          key: const Key('overlay_show_screens'),
          value: layout.showScreens,
          title: l10n.overlayShowScreens,
          subtitle: l10n.neverYourOwn,
          onChanged: (value) => onChanged(layout.copyWith(showScreens: value)),
        ),
        if (layout.showsVideo) ...[
          _Slider(
            label: l10n.videoWidth,
            value: layout.videoWidth,
            min: kMinOverlayVideo,
            max: kMaxOverlayVideo,
            format: (value) => '${value.round()} px',
            onChanged: (value) =>
                onChanged(layout.copyWith(videoWidth: value), write: false),
            onCommit: (value) => onChanged(layout.copyWith(videoWidth: value)),
          ),
          Text(
            l10n.heightFollowsVideo,
            style: context.text.timestamp.copyWith(
              color: context.colors.textMuted,
            ),
          ),
        ],
      ],
    );
  }
}
