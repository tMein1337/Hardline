// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import '../../shell/pane_drag.dart';
import '../../../theme/theme_context.dart';
import '../../activity/activity_navigation.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../shell/floating/floating_card.dart';
import '../../shell/chat_windows.dart';
import '../../shell/split_view.dart';
import '../call_controller_provider.dart';
import '../call_view_prefs.dart';
import '../call_view_provider.dart';
import '../live_participant.dart';
import 'call_stage.dart' show NameChip;
import 'side_call.dart' show callInSideCardProvider;
import '../../../l10n/l10n.dart';

/// Size of the floating video.
const kPipSize = Size(256, 144);

/// Whether the call is somewhere the stage is not showing it: in another
/// room, or behind the chat of its own.
final callOffScreenProvider = Provider<bool>((ref) {
  final controller = ref.watch(callControllerProvider);
  ref.watch(callStatusTickProvider);
  if (!controller.isInCall) return false;
  // With two chats side by side, the call may be in either; or in a chat
  // window of its own, if that is on screen. Not where the main window only
  // shows a note that the chat is elsewhere.
  final windows = ref.watch(chatWindowsProvider);
  final visible = {
    ...ref
        .watch(visibleRoomIdsProvider)
        .difference(ref.watch(roomsInWindowsProvider)),
    for (final entry in windows)
      if (entry.visible) entry.roomId,
  };
  final timeline = ref.watch(timelinePreferredProvider);
  return timeline || !visible.any(controller.isInCallFor);
});

/// Rebuilds what depends on the call whenever the controller changes.
final callStatusTickProvider = NotifierProvider<_CallTick, int>(_CallTick.new);

class _CallTick extends Notifier<int> {
  @override
  int build() {
    final controller = ref.watch(callControllerProvider);
    void bump() => state++;
    controller.addListener(bump);
    ref.onDispose(() => controller.removeListener(bump));
    return 0;
  }
}

/// The call in a small card over the window, while it is not on screen.
///
/// Off unless switched on, in the control bar or in settings. Can be dragged
/// anywhere; a click goes back to the call.
class PipCard extends ConsumerStatefulWidget {
  const PipCard({super.key});

  @override
  ConsumerState<PipCard> createState() => _PipCardState();
}

class _PipCardState extends ConsumerState<PipCard> {
  /// Positioned even when empty: a loose child would size the shell's
  /// stack down to nothing.
  static const _nothing = Positioned(
    right: 0,
    bottom: 0,
    width: 0,
    height: 0,
    child: SizedBox.shrink(),
  );

  /// From the bottom right corner.
  Offset _offset = const Offset(24, 24);

  @override
  Widget build(BuildContext context) {
    final shown =
        ref.watch(pipShownProvider) &&
        ref.watch(callOffScreenProvider) &&
        !ref.watch(callInSideCardProvider);
    if (!shown) return _nothing;
    final controller = ref.watch(callControllerProvider);
    final speaking = ref.watch(_speakingProvider);
    final people = controller.participants;
    final tiles = tilesFor(people);
    final roomId = controller.roomId;
    // A screen first, then whoever talks, then anyone.
    final tile =
        tiles.where((t) => t.feed?.isScreenShare ?? false).firstOrNull ??
        tiles
            .where((t) => speaking.contains(t.person.userId) && t.isVideo)
            .firstOrNull ??
        tiles.where((t) => speaking.contains(t.person.userId)).firstOrNull ??
        tiles.firstOrNull;
    if (tile == null) return _nothing;

    return Positioned(
      right: _offset.dx,
      bottom: _offset.dy,
      // Let a chat that is dragged reach the zone under the card.
      child: IgnorePointer(
        ignoring: ref.watch(paneDragProvider) != null,
        child: GestureDetector(
          onPanUpdate: (d) => setState(() {
            final size = MediaQuery.sizeOf(context);
            _offset = Offset(
              (_offset.dx - d.delta.dx).clamp(0, size.width - kPipSize.width),
              (_offset.dy - d.delta.dy).clamp(0, size.height - kPipSize.height),
            );
          }),
          child: Hoverable(
            key: const Key('call_pip_card'),
            onTap: () {
              if (roomId != null) openRoom(ref, roomId);
              ref.read(timelinePreferredProvider.notifier).showCall();
            },
            builder: (context, hovered) => FloatingCard(
              inCall: true,
              radius: 14,
              child: SizedBox.fromSize(
                size: kPipSize,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: context.colors.videoTilePlaceholder),
                    if (tile.feed case final feed?)
                      lk.VideoTrackRenderer(
                        feed.track,
                        fit: lk.VideoViewFit.contain,
                        mirrorMode: feed.isLocal && !feed.isScreenShare
                            ? lk.VideoViewMirrorMode.mirror
                            : lk.VideoViewMirrorMode.off,
                      )
                    else
                      Center(
                        child: MxAvatar(
                          name: tile.person.displayName,
                          seed: tile.person.userId,
                          mxcUri: tile.person.avatarMxc,
                          size: 56,
                        ),
                      ),
                    Positioned(
                      left: 6,
                      bottom: 6,
                      right: 6,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: NameChip(
                          person: tile.person,
                          screen: tile.feed?.isScreenShare ?? false,
                        ),
                      ),
                    ),
                    if (hovered)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Icon(
                          Icons.open_in_full,
                          size: 16,
                          color: context.colors.textPrimary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final _speakingProvider = NotifierProvider<_Speaking, Set<String>>(
  _Speaking.new,
);

class _Speaking extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final speaking = ref.watch(callControllerProvider).speaking;
    void update() => state = speaking.value.userIds;
    speaking.addListener(update);
    ref.onDispose(() => speaking.removeListener(update));
    return speaking.value.userIds;
  }
}

/// In the chat of the room whose call you are in: one way back to the call.
class BackToCallPill extends ConsumerWidget {
  const BackToCallPill({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    ref.watch(callStatusTickProvider);
    if (!controller.isInCallFor(roomId) ||
        !ref.watch(timelinePreferredProvider)) {
      return const SizedBox.shrink();
    }
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Hoverable(
        key: const Key('back_to_call'),
        onTap: ref.read(timelinePreferredProvider.notifier).showCall,
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: ShapeDecoration(
            color: colors.voiceConnected.withValues(
              alpha: hovered ? 0.32 : 0.2,
            ),
            shape: context.shapes.row(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.graphic_eq, size: 15, color: colors.voiceConnected),
              const SizedBox(width: 6),
              Text(
                l10n.backCall,
                style: context.text.timestamp.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
