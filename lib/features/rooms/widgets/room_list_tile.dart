// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../common/app_tooltip.dart';
import 'package:flutter/material.dart';

import '../../phone/phone_layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../chat/backgrounds/background_picker.dart';
import '../../common/hoverable.dart';
import 'room_avatar.dart';
import '../../common/unread_badge.dart';
import '../../notifications/notification_rules.dart';
import '../../notifications/timed_mute.dart';
import '../../shell/chat_windows.dart';
import '../../shell/split_view.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/join_voice_action.dart';
import '../../activity/widgets/user_context_menu.dart';
import 'join_request_list.dart';
import 'room_manage_dialog.dart';
import 'room_menu.dart';
import '../../voice/voice_participants_provider.dart';
import '../room_list_item.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// One row in the channel column.
///
/// Group rooms get a `#` prefix, which is what a Matrix room alias literally
/// starts with; direct chats get the other person's avatar instead, and group
/// chats theirs with the number of members under the name.
class RoomListTile extends ConsumerWidget {
  const RoomListTile({
    super.key,
    required this.room,
    required this.selected,
    required this.onTap,
    this.onDoubleTap,
    this.pinnedToDock = false,
  });

  final RoomListItem room;
  final bool selected;
  final VoidCallback onTap;

  /// Joins the call, when the setting for it is on and one is running
  /// (`joinOnDoubleClick`). The first click still opens the room at once.
  final VoidCallback? onDoubleTap;

  /// Whether this direct chat is pinned to the spaces dock: a small pin says
  /// so. Pinning itself is done by dragging the row into a pin zone, or from
  /// the person menu.
  final bool pinnedToDock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    // Rows a finger can hit, with the pictures to match.
    final phone = isPhoneLayout(context);

    return Hoverable(
      key: Key('room_tile_${room.id}'),
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      held: ref.watch(backgroundCardRoomProvider.select((id) => id == room.id)),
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
            ? colors.cardSelected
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
            height: room.isGroup
                ? (phone ? 16 : 8) + context.text.sized(36)
                : phone
                ? 52
                : 34,
            decoration: ShapeDecoration(color: background, shape: shapes.row()),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                if (room.isDirect)
                  RoomAvatar(
                    name: room.name,
                    seed: room.id,
                    mxcUri: room.avatarMxc,
                    faces: room.faces,
                    size: room.isGroup ? (phone ? 36 : 28) : (phone ? 34 : 24),
                  )
                else
                  Icon(
                    Icons.tag,
                    size: phone ? 24 : 20,
                    color: colors.textFaint,
                  ),
                SizedBox(width: phone ? 12 : 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EmojiText(
                        room.name,
                        style: labelStyle.copyWith(
                          fontWeight: room.hasUnread
                              ? FontWeight.w600
                              : labelStyle.fontWeight,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (room.groupMembers case final count?)
                        Text(
                          l10n.memberCount(count),
                          style: context.text.timestamp.copyWith(
                            color: colors.textMuted,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (room.isEncrypted) ...[
                  const SizedBox(width: 4),
                  AppTooltip(
                    message: l10n.endEndEncrypted,
                    child: Icon(Icons.lock, size: 12, color: colors.textFaint),
                  ),
                ],
                // A room that does not notify for everything says so.
                _NotifyLevelIcon(roomId: room.id),
                _InWindowIcon(roomId: room.id),
                _BesideMark(roomId: room.id),
                if (pinnedToDock) ...[
                  const SizedBox(width: 4),
                  AppTooltip(
                    message: l10n.pinnedToDockZone,
                    child: Icon(
                      Icons.push_pin_outlined,
                      key: Key('room_pinned_dock_${room.id}'),
                      size: 13,
                      color: colors.textMuted,
                    ),
                  ),
                ],
                JoinRequestIcon(
                  roomId: room.id,
                  onTap: () => RoomManageDialog.show(
                    context,
                    room.id,
                    section: RoomManageSection.members,
                  ),
                ),
                const SizedBox(width: 4),
                _JoinCallIcon(room: room, rowHovered: hovered),
                // Every unread message counts, as a number like the dock has.
                if (room.notificationCount > 0) ...[
                  const SizedBox(width: 6),
                  UnreadBadge(count: room.notificationCount),
                ] else if (room.markedUnread) ...[
                  // Marked unread by hand: nothing to count, so a dot.
                  const SizedBox(width: 6),
                  MarkedUnreadDot(key: Key('room_marked_unread_${room.id}')),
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

/// "Right" on the room in the second of two chats side by side, which the
/// list does not replace (`split_view.dart`).
class _BesideMark extends ConsumerWidget {
  const _BesideMark({required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final beside = ref.watch(
      splitViewProvider.select((split) => split.roomId == roomId),
    );
    if (!beside || isPhoneLayout(context)) return const SizedBox.shrink();
    final colors = context.colors;
    return Container(
      key: Key('room_beside_$roomId'),
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: ShapeDecoration(
        color: colors.textHeader.withValues(alpha: 0.1),
        shape: const StadiumBorder(),
      ),
      child: Text(
        l10n.paneRight,
        style: context.text.timestamp.copyWith(
          fontWeight: FontWeight.w600,
          color: colors.textPrimary,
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
///
/// A direct or group chat has it for the second reason only: a call to people
/// is started from the header of their chat, pinned or not.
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

    // Live from sync, from the provider the participant list under the row is
    // built from, less this device: right after hanging up, its own face can
    // stand there a moment longer.
    final live = ref.watch(joinableCallRunningProvider(room.id));
    if (!live && (room.isDirect || !room.canStartVoice)) {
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
            message: joinCallTooltip(room.voiceJoinability, live: live),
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
