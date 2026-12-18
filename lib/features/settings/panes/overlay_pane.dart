// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../common/app_tooltip.dart';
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
import '../../../theme/app_layout.dart';
import '../../overlay/overlay_wire.dart';
import '../../overlay/widgets/overlay_hud.dart';
import '../widgets/settings_layout.dart';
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
    if (ref.watch(layoutProvider).isFloating) return const _FloatingOverlay();

    final prefs = ref.watch(overlayPrefsProvider);
    final notifier = ref.read(overlayPrefsProvider.notifier);

    return SettingsPane(
      title: l10n.callOverlay,
      description: l10n.showsWhoTalkingTopFull,
      children: [
        const _UnavailableNotice(),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            children: [
              SwitchListTile(
                value: prefs.enabled,
                onChanged: notifier.setEnabled,
                activeThumbColor: context.colors.accent,
                title: Text(
                  l10n.showOverlayDuringCalls,
                  style: context.text.subtitle.copyWith(
                    color: context.colors.textPrimary,
                  ),
                ),
                subtitle: Text(
                  l10n.appearsWhileCallStays,
                  style: context.text.timestamp,
                ),
              ),
              if (OverlayChannel.canExcludeFromCapture)
                SwitchListTile(
                  value: prefs.excludeFromCapture,
                  onChanged: notifier.setExcludeFromCapture,
                  activeThumbColor: context.colors.accent,
                  title: Text(
                    l10n.hideScreenShares,
                    style: context.text.subtitle.copyWith(
                      color: context.colors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    l10n.overlayExistsSoCan,
                    style: context.text.timestamp,
                  ),
                ),
            ],
          ),
        ),

        const SizedBox(height: 8),
        // Stated here rather than left to be discovered, because the failure is
        // silent: the overlay is running correctly and simply cannot be seen.
        SettingsCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 16, color: context.colors.warning),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l10n.overlayCanOnlyDrawn,
                  style: context.text.subtitle,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 24),
        SettingsLabel(l10n.fading),
        SettingsCard(child: _LingerCard(linger: prefs.linger)),

        const SizedBox(height: 24),
        SettingsLabel(l10n.placement),
        SettingsCard(child: _MonitorPicker(prefs: prefs)),

        const SizedBox(height: 24),
        SettingsLabel(l10n.layouts),
        _LayoutList(prefs: prefs),

        const SizedBox(height: 24),
        SettingsLabel(l10n.whichLayoutEachGame),
        _Assignments(prefs: prefs),
      ],
    );
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported();

  @override
  Widget build(BuildContext context) {
    if (context.shapes.floating) {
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
    return SettingsPane(
      title: l10n.callOverlay,
      children: [
        SettingsCard(
          child: Text(
            l10n.callOverlayOnlyAvailable,
            style: context.text.subtitle,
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
    final items = <DropdownMenuItem<String>>[
      DropdownMenuItem(value: '', child: Text(l10n.primaryMonitor)),
      for (final monitor in _monitors)
        if (!monitor.primary)
          DropdownMenuItem(value: monitor.id, child: Text(monitor.label)),
    ];
    final selected = items.any((item) => item.value == widget.prefs.monitorId)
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
        DropdownButton<String>(
          value: selected,
          items: items,
          dropdownColor: colors.floatingSurface,
          style: context.text.subtitle.copyWith(color: colors.textPrimary),
          underline: const SizedBox.shrink(),
          onChanged: (value) => notifier.setMonitor(value ?? ''),
        ),
      ],
    );
  }
}

class _LayoutList extends ConsumerWidget {
  const _LayoutList({required this.prefs});

  final OverlayPrefsState prefs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final notifier = ref.read(overlayPrefsProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final layout in prefs.layouts) ...[
          SettingsCard(
            child: _LayoutEditor(
              layout: layout,
              prefs: prefs,
              onChanged: (next, {bool write = true}) {
                notifier.updateLayout(next, write: write);
                // On release, not on every frame of the drag — `write` is
                // false while a slider is being dragged, which is the same
                // split the write itself uses.
                //
                // Handed the layout rather than merely poked, because the
                // write above only reaches the controller a rebuild later:
                // asking it to re-evaluate here would compute the old value,
                // and the new one would not land until something else caused
                // a reconcile.
                if (write) {
                  ref.read(overlayControllerProvider).applyLayoutNow(next);
                }
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => notifier.addLayout(
              l10n.layoutLayoutsCount(prefs.layouts.length + 1),
              copyOf: prefs.layoutById(prefs.defaultLayoutId),
            ),
            icon: Icon(Icons.add, size: 16, color: colors.accent),
            label: Text(
              l10n.newLayout2,
              style: TextStyle(color: colors.accent),
            ),
          ),
        ),
      ],
    );
  }
}

class _LayoutEditor extends ConsumerWidget {
  const _LayoutEditor({
    required this.layout,
    required this.prefs,
    required this.onChanged,
  });

  final OverlayLayout layout;
  final OverlayPrefsState prefs;
  final void Function(OverlayLayout layout, {bool write}) onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final notifier = ref.read(overlayPrefsProvider.notifier);
    final isDefault = prefs.defaultLayoutId == layout.id;
    final users = prefs.executablesFor(layout.id);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextFormField(
                initialValue: layout.name,
                style: context.text.subtitle.copyWith(
                  color: colors.textPrimary,
                ),
                decoration: const InputDecoration(isDense: true),
                onChanged: (value) =>
                    onChanged(layout.copyWith(name: value), write: false),
                onFieldSubmitted: (value) =>
                    onChanged(layout.copyWith(name: value)),
              ),
            ),
            const SizedBox(width: 8),
            if (isDefault)
              AppTooltip(
                message: l10n.anythingWithoutLayoutOwn,
                child: Icon(Icons.star, size: 16, color: colors.accent),
              )
            else
              TextButton(
                onPressed: () => notifier.setDefaultLayout(layout.id),
                child: Text(
                  l10n.makeDefault,
                  style: TextStyle(
                    color: colors.textMuted,
                    fontSize: context.text.sized(12),
                  ),
                ),
              ),
            _MoveOverlayButton(layoutId: layout.id),
            IconButton(
              tooltip: l10n.duplicate,
              iconSize: 16,
              icon: Icon(Icons.copy, color: colors.textFaint),
              onPressed: () => notifier.addLayout(
                l10n.layoutCopy(layout.label),
                copyOf: layout,
              ),
            ),
            IconButton(
              tooltip: prefs.layouts.length <= 1
                  ? l10n.lastLayoutCannotDeleted
                  : l10n.delete,
              iconSize: 16,
              icon: Icon(
                Icons.delete_outline,
                color: colors.voiceControlDanger,
              ),
              onPressed: prefs.layouts.length <= 1
                  ? null
                  : () => notifier.removeLayout(layout.id),
            ),
          ],
        ),
        if (users.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 6),
            child: Text(
              l10n.usedUsers(users.join(', ')),
              style: context.text.timestamp,
            ),
          ),
        _Slider(
          label: l10n.avatarSize,
          value: layout.avatarSize,
          min: kMinOverlayAvatar,
          max: kMaxOverlayAvatar,
          format: (value) => '${value.round()} px',
          onChanged: (value) =>
              onChanged(layout.copyWith(avatarSize: value), write: false),
          onCommit: (value) => onChanged(layout.copyWith(avatarSize: value)),
        ),
        _Slider(
          label: l10n.visibleWhenTalking,
          value: layout.activeOpacity,
          min: 0,
          max: 1,
          // Zero is allowed and is not a mistake: "never show me anything"
          // with the overlay still switched on is a coherent thing to want
          // while it is set up, or while a particular game needs the screen.
          format: (value) =>
              value == 0 ? l10n.nothingAll : '${(value * 100).round()}%',
          onChanged: (value) =>
              onChanged(layout.copyWith(activeOpacity: value), write: false),
          onCommit: (value) => onChanged(layout.copyWith(activeOpacity: value)),
        ),
        _Slider(
          label: l10n.visibleWhenSilent,
          value: layout.idleOpacity,
          min: 0,
          max: 1,
          // "Nothing at all", not "Invisible", because that is now literally
          // what happens. The fade is applied to the whole window rather than
          // to the individual entries — a layered window has no per-pixel
          // transparency to give them — so at zero the overlay does not dim,
          // it disappears, and somebody who switched the feature on and sees
          // an empty screen has no way to tell that from it being broken.
          format: (value) =>
              value == 0 ? l10n.nothingAll : '${(value * 100).round()}%',
          onChanged: (value) =>
              onChanged(layout.copyWith(idleOpacity: value), write: false),
          onCommit: (value) => onChanged(layout.copyWith(idleOpacity: value)),
        ),
        if (layout.activeOpacity == 0 || layout.idleOpacity == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              // Both at zero is the state worth naming loudest: the feature is
              // switched on, the window is up, and nothing will ever be drawn
              // — which from the outside is indistinguishable from it being
              // broken.
              layout.activeOpacity == 0 && layout.idleOpacity == 0
                  ? l10n.bothZeroSoOverlay
                  : layout.activeOpacity == 0
                  ? l10n.zeroOverlayStaysHidden
                  : l10n.zeroWholeOverlayVanishes,
              style: context.text.timestamp.copyWith(
                color: context.colors.warning,
              ),
            ),
          ),
        if (OverlayChannel.hasVideo)
          _VideoSettings(layout: layout, onChanged: onChanged),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: layout.showNames,
          activeThumbColor: colors.accent,
          onChanged: (value) => onChanged(layout.copyWith(showNames: value)),
          title: Text(
            l10n.showNames,
            style: context.text.subtitle.copyWith(color: colors.textPrimary),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: layout.horizontal,
          activeThumbColor: colors.accent,
          onChanged: (value) => onChanged(layout.copyWith(horizontal: value)),
          title: Text(
            l10n.layPeopleOutAcross,
            style: context.text.subtitle.copyWith(color: colors.textPrimary),
          ),
        ),
        Text(l10n.positionMoveDragDone, style: context.text.timestamp),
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
///
/// A compact text button in the floating layouts, an icon beside Duplicate
/// and Delete in the legacy one.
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
    if (context.shapes.floating) {
      return TextButton(
        key: key,
        style: _compactButton(context),
        onPressed: onPressed,
        child: Text(l10n.moveOverlay),
      );
    }
    return IconButton(
      key: key,
      tooltip: l10n.moveOverlay,
      iconSize: 16,
      icon: Icon(Icons.open_with, color: context.colors.textMuted),
      onPressed: onPressed,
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
            activeColor: context.shapes.floating
                ? null
                : colors.volumeSliderActive,
            inactiveColor: context.shapes.floating
                ? null
                : colors.volumeSliderTrack,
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

/// Which executable gets which layout, and the control that adds one.
class _Assignments extends ConsumerWidget {
  const _Assignments({required this.prefs});

  final OverlayPrefsState prefs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final notifier = ref.read(overlayPrefsProvider.notifier);
    final controller = ref.watch(overlayControllerProvider);
    final entries = prefs.assignments.keys.toList()..sort();

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (entries.isEmpty)
            Text(
              l10n.everyApplicationUsesDefault,
              style: context.text.subtitle,
            ),
          for (final executable in entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      executable,
                      style: context.text.subtitle.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  DropdownButton<String>(
                    value: prefs.assignments[executable],
                    dropdownColor: colors.floatingSurface,
                    underline: const SizedBox.shrink(),
                    style: context.text.subtitle.copyWith(
                      color: colors.textPrimary,
                    ),
                    items: [
                      for (final layout in prefs.layouts)
                        DropdownMenuItem(
                          value: layout.id,
                          child: Text(layout.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) notifier.assign(executable, value);
                    },
                  ),
                  IconButton(
                    tooltip: l10n.backDefaultLayout,
                    iconSize: 16,
                    icon: Icon(Icons.close, color: colors.textFaint),
                    onPressed: () => notifier.unassign(executable),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          // The only way to name an application without asking somebody to type
          // an executable name from memory: whatever they last had in front of
          // them. Which, on the way back from a game, is the game.
          _AssignForeground(
            prefs: prefs,
            executable: controller.foregroundExecutable,
          ),
        ],
      ),
    );
  }
}

class _AssignForeground extends ConsumerWidget {
  const _AssignForeground({required this.prefs, required this.executable});

  final OverlayPrefsState prefs;
  final String executable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;

    if (executable.isEmpty || prefs.assignments.containsKey(executable)) {
      return Text(l10n.switchGameBackThen, style: context.text.timestamp);
    }

    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.lastApplicationWereExecutable(executable),
            style: context.text.subtitle,
          ),
        ),
        DropdownButton<String>(
          hint: Text(l10n.assign, style: TextStyle(color: colors.accent)),
          value: null,
          dropdownColor: colors.floatingSurface,
          underline: const SizedBox.shrink(),
          items: [
            for (final layout in prefs.layouts)
              DropdownMenuItem(value: layout.id, child: Text(layout.label)),
          ],
          onChanged: (value) {
            if (value == null) return;
            ref.read(overlayPrefsProvider.notifier).assign(executable, value);
          },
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
