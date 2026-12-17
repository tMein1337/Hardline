// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../activity/activity_navigation.dart';
import '../../common/context_card.dart';
import '../../../core/util/display_name.dart';
import '../../rooms/room_widgets/room_widgets_dialog.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/chat_windows.dart';
import '../../voice/direct_calls/direct_calls.dart';
import '../devtools/devtools_dialog.dart';
import '../export/export_dialog.dart';
import '../report_content.dart';
import '../../../l10n/l10n.dart';

/// The "…" at the end of the chat header: what is done to the conversation
/// as a whole rather than to one message.
class ChatMoreButton extends ConsumerWidget {
  const ChatMoreButton({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IconButton(
      key: const Key('chat_header_more'),
      tooltip: l10n.more,
      iconSize: 18,
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.more_horiz, color: context.colors.textMuted),
      onPressed: () => showContextCard<void>(
        context,
        width: 232,
        builder: (_) =>
            ContextMenuCard(actions: chatMoreActions(context, ref, roomId)),
      ),
    );
  }
}

/// The entries of the chat's "…" card. [host] is where the card was opened;
/// it is closed by the time an action runs.
List<CardAction> chatMoreActions(
  BuildContext host,
  WidgetRef ref,
  String roomId,
) {
  final room = ref.read(clientProvider).getRoomById(roomId);
  if (room == null) return const [];
  return [
    CardAction(
      key: const Key('chat_more_first_unread'),
      label: l10n.jumpFirstUnread,
      icon: Icons.vertical_align_top,
      onTap: () => jumpToFirstUnread(host, ref, room),
    ),
    CardAction(
      key: const Key('chat_more_jump_date'),
      label: l10n.jumpDate,
      icon: Icons.event_outlined,
      onTap: () => jumpToDate(host, ref, room),
    ),
    if (room.directChatMatrixID case final partner?) ...[
      CardAction(
        key: const Key('chat_more_direct_voice'),
        label: l10n.ringPartnerVoice(_firstName(room, partner)),
        icon: Icons.call_outlined,
        onTap: () => _ring(host, ref, room, partner, video: false),
      ),
      CardAction(
        key: const Key('chat_more_direct_video'),
        label: l10n.ringPartnerVideo(_firstName(room, partner)),
        icon: Icons.videocam_outlined,
        onTap: () => _ring(host, ref, room, partner, video: true),
      ),
      kContextDivider,
    ],
    if (ref.read(chatWindowsProvider.notifier).supported &&
        !ChatWindowScope.of(host)) ...[
      CardAction(
        key: const Key('chat_more_open_window'),
        label: l10n.openInNewWindow,
        icon: Icons.open_in_new,
        onTap: () => ref
            .read(chatWindowsProvider.notifier)
            .open(
              roomId,
              roomName: displaySafeName(room.getLocalizedDisplayname()),
            ),
      ),
      kContextDivider,
    ],
    CardAction(
      key: const Key('chat_more_widgets'),
      label: l10n.widgets,
      icon: Icons.widgets_outlined,
      onTap: () => showRoomWidgets(host, room),
    ),
    CardAction(
      key: const Key('chat_more_export'),
      label: l10n.exportChat2,
      icon: Icons.download_outlined,
      onTap: () => showExportChat(host, room),
    ),
    kContextDivider,
    CardAction(
      key: const Key('chat_more_devtools'),
      label: l10n.developerTools2,
      icon: Icons.code,
      onTap: () => showDevtools(host, room),
    ),
    if (!room.isDirectChat)
      CardAction(
        key: const Key('chat_more_report'),
        label: l10n.reportRoom,
        icon: Icons.flag_outlined,
        danger: true,
        onTap: () => reportContent(
          host,
          client: room.client,
          target: ReportTarget.room,
          roomId: room.id,
        ),
      ),
  ];
}

String _firstName(Room room, String userId) {
  final name = displaySafeName(
    room.unsafeGetUserFromMemoryOrFallback(userId).calcDisplayname(),
  );
  return name.split(' ').first;
}

/// A one-to-one call the old way (`m.call.invite`), for people whose app
/// rings rather than joins a room's call: Element in a direct chat,
/// FluffyChat.
Future<void> _ring(
  BuildContext host,
  WidgetRef ref,
  Room room,
  String userId, {
  required bool video,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(host);
  try {
    await ref.read(directCallsProvider).start(room, userId, video: video);
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.couldNotCallError(error))),
    );
  }
}

/// Scrolls to where this account stopped reading: the fully-read marker,
/// which every client of the account moves, not only this one.
void jumpToFirstUnread(BuildContext host, WidgetRef ref, Room room) {
  final marker = room.fullyRead;
  final caughtUp =
      marker.isEmpty ||
      marker == room.lastEvent?.eventId ||
      (room.notificationCount == 0 && !room.hasNewMessages);
  if (caughtUp) {
    ScaffoldMessenger.maybeOf(
      host,
    )?.showSnackBar(SnackBar(content: Text(l10n.nothingUnreadHere)));
    return;
  }
  jumpToMessage(ref, room.id, marker, deep: true);
}

/// Asks for a day and scrolls to the first message of it, found by the
/// server (`/timestamp_to_event`), so the history in between need not be
/// read first to know where to go.
Future<void> jumpToDate(BuildContext host, WidgetRef ref, Room room) async {
  final now = DateTime.now();
  final create = room.getState(EventTypes.RoomCreate);
  final created = create is Event ? create.originServerTs.toLocal() : null;
  final first = created == null || created.isAfter(now)
      ? DateTime(2014)
      : DateTime(created.year, created.month, created.day);
  final day = await showDatePicker(
    context: host,
    initialDate: now,
    firstDate: first,
    lastDate: now,
    helpText: l10n.jumpDate2,
  );
  if (day == null || !host.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(host);
  try {
    final found = await room.client.getEventByTimestamp(
      room.id,
      DateTime(day.year, day.month, day.day).millisecondsSinceEpoch,
      Direction.f,
    );
    jumpToMessage(ref, room.id, found.eventId, deep: true);
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.couldNotFindDay(error))),
    );
  }
}
