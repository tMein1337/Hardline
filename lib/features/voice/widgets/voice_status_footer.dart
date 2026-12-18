// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../call_controller_provider.dart';
import '../floating/side_call.dart' show callOnStageProvider;
import '../livekit_call_controller.dart';
import '../voice_prefs_controller.dart';
import '../wayland_screencast.dart';
import '../../../core/util/display_name.dart';
import 'screen_share_menu.dart';
import 'screen_source_picker.dart';
import '../../../l10n/l10n.dart';

/// Connection status and call controls, above the user footer.
///
/// Collapses to nothing when not in a call, so the sidebar is unchanged for
/// anyone who never joins one.
class VoiceStatusFooter extends ConsumerWidget {
  const VoiceStatusFooter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    // The big call view brings its own controls; the tile is for when you
    // look at something else and the call carries on out of sight.
    final onStage = context.shapes.floating && ref.watch(callOnStageProvider);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.status == CallStatus.idle || onStage) {
          return const SizedBox.shrink();
        }

        final colors = context.colors;
        final (label, color) = switch (controller.status) {
          CallStatus.connected => (l10n.voiceConnected, colors.voiceConnected),
          CallStatus.joining => (l10n.connecting, colors.voiceConnecting),
          CallStatus.leaving => (l10n.disconnecting, colors.voiceConnecting),
          CallStatus.failed => (
            controller.error ?? l10n.connectionFailed,
            colors.voiceError,
          ),
          CallStatus.idle => ('', colors.textMuted),
        };

        final roomName = _roomName(ref, controller.roomId);

        if (context.shapes.floating) {
          return _FloatingCallTile(
            controller: controller,
            label: label,
            color: color,
            roomName: roomName,
          );
        }

        return Container(
          color: colors.voiceControlBar,
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    controller.status == CallStatus.failed
                        ? Icons.error_outline
                        : Icons.signal_cellular_alt,
                    size: 16,
                    color: color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    // The detail hangs off a tooltip rather than the line
                    // itself: this row is one clipped line in a narrow
                    // sidebar, and a sentence long enough to say which half of
                    // the stack gave up would be ellipsised to nothing.
                    child: AppTooltip(
                      message: controller.errorDetail ?? label,
                      child: Text(
                        label,
                        style: context.text.subtitle.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
              if (roomName != null) ...[
                const SizedBox(height: 2),
                Text(
                  roomName,
                  style: context.text.timestamp,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 6),
              _Controls(controller: controller),
            ],
          ),
        );
      },
    );
  }

  String? _roomName(WidgetRef ref, String? roomId) {
    if (roomId == null) return null;
    final room = ref.read(clientProvider).getRoomById(roomId);
    final name = room?.getLocalizedDisplayname();
    return name == null ? null : displaySafeName(name);
  }
}

/// How a call button looks, independent of the layout drawing it.
enum _Tone {
  /// Nothing switched on: the plain button.
  idle,

  /// Something of yours is going out (camera, screen).
  active,

  /// Muted or deafened: you cannot be heard, or cannot hear.
  off,

  /// Hang up.
  danger,
}

class _CallButton {
  const _CallButton({
    required this.icon,
    required this.tooltip,
    required this.tone,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final _Tone tone;
  final VoidCallback? onPressed;

  /// The legacy bar's colour slot for this state, where it has its own.
  final Color? color;
}

List<_CallButton> _callButtons(
  BuildContext context,
  WidgetRef ref,
  LiveKitCallController controller,
) {
  final colors = context.colors;
  final live = controller.isInCall;
  return [
    _CallButton(
      icon: controller.cameraOn ? Icons.videocam : Icons.videocam_off,
      tooltip: controller.cameraOn ? l10n.turnOffCamera : l10n.turnCamera2,
      tone: controller.cameraOn ? _Tone.active : _Tone.idle,
      color: controller.cameraOn
          ? colors.voiceControlIconActive
          : colors.voiceControlIcon,
      onPressed: live
          ? () => controller.setCameraEnabled(!controller.cameraOn)
          : null,
    ),
    _CallButton(
      icon: controller.screenSharing
          ? Icons.stop_screen_share
          : Icons.screen_share,
      tooltip: switch (controller.shares.length) {
        0 => l10n.shareScreen2,
        1 => l10n.sharingScreen,
        final count => l10n.sharingCountScreens(count),
      },
      tone: controller.screenSharing ? _Tone.active : _Tone.idle,
      color: controller.screenSharing
          ? colors.voiceControlIconActive
          : colors.voiceControlIcon,
      onPressed: live ? () => shareScreenButton(context, ref) : null,
    ),
    _CallButton(
      icon: controller.micMuted ? Icons.mic_off : Icons.mic,
      tooltip: controller.micMuted ? l10n.unmute : l10n.mute,
      tone: controller.micMuted ? _Tone.off : _Tone.idle,
      color: controller.micMuted
          ? colors.voiceMutedIcon
          : colors.voiceControlIcon,
      onPressed: live
          ? () => controller.setMicMuted(!controller.micMuted)
          : null,
    ),
    _CallButton(
      icon: controller.deafened ? Icons.headset_off : Icons.headset,
      tooltip: controller.deafened ? l10n.undeafen : l10n.deafen,
      tone: controller.deafened ? _Tone.off : _Tone.idle,
      color: controller.deafened
          ? colors.voiceDeafenedIcon
          : colors.voiceControlIcon,
      onPressed: live
          ? () => controller.setDeafened(!controller.deafened)
          : null,
    ),
    _CallButton(
      icon: Icons.call_end,
      tooltip: l10n.disconnect,
      tone: _Tone.danger,
      color: colors.voiceControlDanger,
      onPressed: controller.status == CallStatus.leaving
          ? null
          : () => controller.leave(),
    ),
  ];
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.controller});

  final LiveKitCallController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      children: [
        for (final button in _callButtons(context, ref, controller))
          Expanded(
            child: _ControlButton(
              icon: button.icon,
              tooltip: button.tooltip,
              color: button.color!,
              onPressed: button.onPressed,
            ),
          ),
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return AppTooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(
          icon,
          size: 18,
          color: onPressed == null ? context.colors.textFaint : color,
        ),
        visualDensity: VisualDensity.compact,
        splashRadius: 18,
      ),
    );
  }
}

/// The call status in the floating layouts: a tile in the room card like the
/// account below it, rather than the legacy bar laid across the card.
///
/// Status and room on top, then round buttons as in the call's own control
/// bar: soft when idle, tinted red while you are muted or deafened, and a
/// solid red one to hang up, set apart by a thin divider.
class _FloatingCallTile extends ConsumerWidget {
  const _FloatingCallTile({
    required this.controller,
    required this.label,
    required this.color,
    required this.roomName,
  });

  final LiveKitCallController controller;
  final String label;
  final Color color;
  final String? roomName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final buttons = _callButtons(context, ref, controller);
    final failed = controller.status == CallStatus.failed;

    return Container(
      key: const Key('call_tile'),
      // The account card below keeps its own 8 px all round, so this only
      // needs its top and sides.
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      decoration: ShapeDecoration(
        color: colors.listItemHover,
        shape: context.shapes.row(),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (failed)
                Icon(Icons.error_outline, size: 14, color: color)
              else
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: AppTooltip(
                  message: controller.errorDetail ?? label,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: label,
                          style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (roomName != null)
                          TextSpan(
                            text: ' · $roomName',
                            style: TextStyle(color: colors.textMuted),
                          ),
                      ],
                    ),
                    style: context.text.subtitle.copyWith(
                      fontSize: context.text.sized(13),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final button in buttons.take(buttons.length - 1))
                _RoundCallButton(button: button),
              Container(width: 1, height: 22, color: colors.cardBorder),
              _RoundCallButton(button: buttons.last),
            ],
          ),
        ],
      ),
    );
  }
}

class _RoundCallButton extends StatelessWidget {
  const _RoundCallButton({required this.button});

  final _CallButton button;

  static const _size = 34.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = button.onPressed != null;
    return AppTooltip(
      message: button.tooltip,
      child: Hoverable(
        onTap: button.onPressed,
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        builder: (context, hovered) {
          final lift = hovered && enabled;
          final (Color background, Color foreground) = switch (button.tone) {
            _Tone.idle => (
              colors.textHeader.withValues(alpha: lift ? 0.16 : 0.08),
              colors.textHeader,
            ),
            _Tone.active => (
              colors.textHeader.withValues(alpha: lift ? 0.28 : 0.2),
              colors.textHeader,
            ),
            _Tone.off => (
              button.color!.withValues(alpha: lift ? 0.3 : 0.2),
              button.color!,
            ),
            _Tone.danger => (
              lift
                  ? Color.lerp(button.color!, colors.textHeader, 0.12)!
                  : button.color!,
              Colors.white,
            ),
          };
          return AnimatedScale(
            scale: lift ? 1.06 : 1,
            duration: const Duration(milliseconds: 160),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: _size,
              height: _size,
              decoration: ShapeDecoration(
                color: background,
                shape: context.shapes.rounded(_size / 2),
              ),
              child: Icon(
                button.icon,
                size: 18,
                color: enabled ? foreground : colors.textFaint,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The screen-share button.
///
/// Nothing shared yet means there is nothing to choose between: go straight
/// to the picker. Once something is up, the button opens the list instead —
/// with several shares running, "stop sharing" is no longer a question with
/// one answer.
Future<void> shareScreenButton(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(callControllerProvider);
  if (controller.screenSharing) {
    await ScreenShareMenu.show(
      context,
      onAddShare: () => _pickAndShare(context, ref),
    );
    return;
  }
  await _pickAndShare(context, ref);
}

Future<void> _pickAndShare(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(callControllerProvider);
  // On a Linux Wayland session flutter_webrtc's capturer must not be
  // touched: its bundled libwebrtc only knows X11, gets no capturer at
  // all here, and listing sources dereferences that null capturer, which
  // takes the whole app down. The desktop's portal picks instead, in its
  // own dialog; see `WaylandScreencast`.
  if (WaylandScreencast.applies) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (await WaylandScreencast.isAvailable()) {
      await controller.startWaylandScreenShare(
        withSystemAudio: ref.read(voicePrefsProvider).shareAllProgramsAudio,
      );
    } else {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.screenSharingWaylandNeeds)),
      );
    }
    return;
  }

  // Ours, not livekit_client's. Theirs is hard-coded white, offers every
  // shell window Windows will admit to, and returns an id with the window
  // title thrown away — see `ScreenSourcePicker` for the full account.
  final source = await ScreenSourcePicker.show(context);
  if (source == null) return;

  // Whether to include system audio is a stored setting rather than another
  // prompt here: it can cause echo, so it deserves a considered choice made
  // once in settings, not a checkbox clicked in a hurry.
  await controller.startScreenShare(
    source.id,
    withSystemAudio: ref.read(voicePrefsProvider).shareSystemAudio,
    name: source.name,
  );
}
