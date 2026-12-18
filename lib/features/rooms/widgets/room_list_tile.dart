// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../common/app_tooltip.dart';
import 'package:flutter/material.dart';

import '../../phone/phone_layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../common/unread_badge.dart';
import '../../notifications/notification_rules.dart';
import '../../notifications/timed_mute.dart';
import '../../shell/chat_windows.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/join_voice_action.dart';
import '../../voice/voice_joinability.dart';
import '../../activity/widgets/user_context_menu.dart';
import 'room_menu.dart';
import '../../voice/voice_participants_provider.dart';
import '../room_list_item.dart';
import '../../../l10n/l10n.dart';
import '../../voice/calls_available.dart';

/// One row in the channel column.
///
/// Group rooms get a `#` prefix, which is what a Matrix room alias literally
/// starts with; direct chats get the other person's avatar instead.
class RoomListTile extends StatelessWidget {
  const RoomListTile({
    super.key,
    required this.room,
    required this.selected,
    required this.onTap,
    this.onDoubleTap,
    this.pinned = false,
    this.onTogglePin,
  });

  final RoomListItem room;
  final bool selected;
  final VoidCallback onTap;

  /// Joins the call, when the setting for it is on.
  ///
  /// Null otherwise, and that is load-bearing rather than tidy: a
  /// `GestureDetector` holding both gestures delays every single tap by the
  /// double-tap timeout, so passing a handler unconditionally would make
  /// switching rooms feel slow for everybody who never asked for this.
  final VoidCallback? onDoubleTap;

  /// Whether this direct chat is pinned to the spaces dock.
  final bool pinned;

  /// Pins or unpins it. Null where pinning is not offered: the legacy column,
  /// and anything that is not a direct chat.
  final VoidCallback? onTogglePin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    // Rows a finger can hit, with the pictures to match.
    final phone = isPhoneLayout(context);

    return Hoverable(
      key: Key('room_tile_${room.id}'),
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      // A channel manages itself; a direct chat is really a person, so it
      // opens the person. Both are right-click, because both are "tell me
      // about this row" — it is the row that differs, not the gesture.
      //
      // The room dialog is still reachable for a chat: `UserContextMenu` has
      // a way through to it, so leaving one is not stranded behind knowing to
      // right-click somewhere else.
      onSecondaryTap: room.directUserId == null
          ? () => openRoomMenu(context, room.id)
          : () => UserContextMenu.show(
              context,
              userId: room.directUserId!,
              displayName: room.name,
              avatarMxc: room.avatarMxc,
              roomId: room.id,
            ),
      builder: (context, hovered) {
        final background = selected
            ? (context.shapes.floating
                  ? colors.cardSelected
                  : colors.listItemSelected)
            : hovered
            ? colors.listItemHover
            : Colors.transparent;

        // Unread rooms read brighter and bolder.
        final showAsActive = selected || hovered || room.hasUnread;
        final labelStyle = showAsActive
            ? context.text.channelNameActive
            : context.text.channelName;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          child: Container(
            height: phone ? 52 : 34,
            decoration: ShapeDecoration(color: background, shape: shapes.row()),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                if (room.isDirect)
                  MxAvatar(
                    name: room.name,
                    seed: room.id,
                    mxcUri: room.avatarMxc,
                    size: phone ? 34 : 24,
                  )
                else
                  Icon(
                    Icons.tag,
                    size: phone ? 24 : 20,
                    color: colors.textFaint,
                  ),
                SizedBox(width: phone ? 12 : 8),
                Expanded(
                  child: Text(
                    room.name,
                    style: labelStyle.copyWith(
                      fontWeight: room.hasUnread
                          ? FontWeight.w600
                          : labelStyle.fontWeight,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (room.isEncrypted) ...[
                  const SizedBox(width: 4),
                  AppTooltip(
                    message: l10n.endEndEncrypted,
                    child: Icon(Icons.lock, size: 12, color: colors.textFaint),
                  ),
                ],
                // Legacy stays as it was; the floating layouts show a room
                // that does not notify for everything.
                if (shapes.floating) _NotifyLevelIcon(roomId: room.id),
                _InWindowIcon(roomId: room.id),
                // A finger cannot hover: on a phone the pin is always there.
                if (onTogglePin case final toggle?
                    when hovered || pinned || phone) ...[
                  const SizedBox(width: 4),
                  AppTooltip(
                    message: pinned ? l10n.unpinSpacesDock : l10n.pinSpacesDock,
                    child: Hoverable(
                      key: Key('room_pin_${room.id}'),
                      onTap: toggle,
                      builder: (context, iconHovered) {
                        final icon = Icon(
                          pinned ? Icons.push_pin : Icons.push_pin_outlined,
                          size: phone ? 18 : 14,
                          color: iconHovered
                              ? colors.textHeader
                              : colors.textFaint,
                        );
                        return phone
                            ? SizedBox.square(
                                dimension: kPhoneTouchTarget,
                                child: Center(child: icon),
                              )
                            : icon;
                      },
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                _JoinCallIcon(room: room, rowHovered: hovered),
                // The floating layouts count every unread message, as a number
                // like the dock does; the legacy column badges mentions only.
                if (shapes.floating && room.notificationCount > 0) ...[
                  const SizedBox(width: 6),
                  UnreadBadge(count: room.notificationCount),
                ] else if (!shapes.floating && room.hasMention) ...[
                  const SizedBox(width: 6),
                  UnreadBadge(count: room.highlightCount),
                ] else if (room.markedUnread) ...[
                  // Marked unread by hand: nothing to count, so a dot.
                  const SizedBox(width: 6),
                  AppTooltip(
                    message: l10n.markedUnread,
                    child: Container(
                      key: Key('room_marked_unread_${room.id}'),
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: colors.unreadBadge,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A bell for a room set to mentions only or to nothing; nothing at all for
/// a room that notifies for every message, which is most of them.
class _NotifyLevelIcon extends ConsumerWidget {
  const _NotifyLevelIcon({required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(roomNotifyLevelProvider(roomId));
    if (level == RoomNotifyLevel.all) return const SizedBox.shrink();
    final mute = level == RoomNotifyLevel.off
        ? ref.watch(timedMuteProvider(roomId))
        : null;
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: AppTooltip(
        message: mute != null
            ? l10n.mutedUntil(
                formatMuteEnd(mute.until, ref.read(clockProvider)()),
              )
            : level == RoomNotifyLevel.off
            ? l10n.notificationsOff
            : l10n.mentionsKeywordsOnly,
        child: Icon(
          level == RoomNotifyLevel.off
              ? Icons.notifications_off_outlined
              : Icons.notifications_paused_outlined,
          key: Key('room_notify_icon_$roomId'),
          size: 13,
          color: colors.textFaint,
        ),
      ),
    );
  }
}

/// A window for a room that is open in a window of its own; a click on the
/// row brings that window forward (`pickRoomFromList`).
class _InWindowIcon extends ConsumerWidget {
  const _InWindowIcon({required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final windowed = ref.watch(
      roomsInWindowsProvider.select((rooms) => rooms.contains(roomId)),
    );
    if (!windowed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: AppTooltip(
        message: l10n.inOwnWindowShowIt,
        child: Icon(
          Icons.open_in_new,
          key: Key('room_in_window_$roomId'),
          size: 13,
          color: context.colors.textMuted,
        ),
      ),
    );
  }
}

/// The green phone that joins this channel's call.
///
/// Sits beside the encryption padlock rather than in the chat header so the
/// affordance is where the channel is — you can start a call without opening
/// the room first, which is how a voice channel is supposed to behave.
///
/// **Shown for two different reasons**, and it used to be shown for only the
/// first:
///
///  1. We may start a call here — `RoomListItem.canStartVoice`, which is a
///     pure power-level question.
///  2. A call is already running here, whatever our power levels say.
///
/// The second is why this changed. `joinabilityOf` answers `forbidden` for an
/// ordinary member of a room with Synapse's default `state_default: 50`, which
/// is the *normal* first answer rather than an edge case — so somebody else
/// starting a call left the row looking exactly like a text channel, with no
/// glyph and nothing to click. The participants did appear underneath the row,
/// which made it worse: visibly a call, with no way in and no explanation.
class _JoinCallIcon extends ConsumerWidget {
  const _JoinCallIcon({required this.room, required this.rowHovered});

  final RoomListItem room;

  /// Dimmed until the row is hovered. A saturated green on every channel at
  /// once would fight the unread badges for attention, which matter more.
  final bool rowHovered;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final controller = ref.watch(callControllerProvider);

    // Live from sync: this is the same provider the participant list under the
    // row is built from, so the glyph and the faces cannot disagree.
    final live = ref.watch(voiceParticipantsProvider(room.id)).isNotEmpty;
    if (!callsAvailable || (!room.canStartVoice && !live)) {
      return const SizedBox.shrink();
    }

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        // Already in this room's call: leaving lives in the voice footer, so a
        // second control here would be a green phone that does nothing.
        if (controller.isInCallFor(room.id)) return const SizedBox.shrink();

        return Hoverable(
          onTap: () => joinVoiceCall(context, room.id, room.voiceJoinability),
          builder: (context, iconHovered) => AppTooltip(
            // The glyph is identical whether joining is one click, needs the
            // room's power levels changed first, or is not open to us at all.
            // Saying which is the only way to know before pressing it.
            message: switch (room.voiceJoinability) {
              VoiceJoinability.joinable =>
                live ? l10n.joinCallProgress : l10n.joinVoiceCall,
              VoiceJoinability.needsEnabling => l10n.enableCallsChannelThen,
              VoiceJoinability.forbidden => l10n.callRunningButOnly,
              VoiceJoinability.notJoined => l10n.joinRoomFirst,
            },
            child: Padding(
              // Widens the hit target without changing the row's height.
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: Icon(
                Icons.call,
                size: 14,
                // A call already in progress is worth seeing without hovering
                // for it; an empty channel we merely *could* call in is not.
                color: live || iconHovered || rowHovered
                    ? colors.voiceConnected
                    : colors.voiceConnected.withValues(alpha: 0.5),
              ),
            ),
          ),
        );
      },
    );
  }
}
