// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/matrix/hardline_client.dart';
import '../../../core/matrix/plain_sends.dart';
import '../../../core/matrix/group_chats.dart';
import '../../phone/phone_layout.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../chat/backgrounds/background_picker.dart';
import '../../common/context_card.dart';
import '../../notifications/notification_rules.dart';
import '../../notifications/widgets/timed_mute_row.dart';
import '../../people/person_cards.dart';
import '../../settings/widgets/settings_layout.dart';
import '../../shell/selection_providers.dart';
import '../../shell/chat_windows.dart';
import '../../shell/floating/dock_entries_provider.dart';
import '../../shell/split_view.dart';
import '../../spaces/space_summary.dart';
import '../room_admin.dart';
import '../../../core/matrix/room_capabilities.dart';
import '../../spaces/widgets/add_existing_rooms_dialog.dart';
import '../../spaces/widgets/invite_people_dialog.dart';
import '../room_cards_open.dart';
import '../room_tags.dart';
import 'room_manage_dialog.dart';
import '../../../l10n/l10n.dart';
import '../../common/notice.dart';
import '../../common/emoji_text.dart';

/// Right-click on a room or space.
///
/// A card at the mouse with the everyday actions and a way into the full
/// settings.
///
/// [context] is the room's own entry in a list. That can go while the menu is
/// open, when the room moves out of view, so the actions run from the
/// navigator instead.
Future<void> openRoomMenu(BuildContext context, String roomId) {
  final host = Navigator.of(context).context;
  return whileRoomCardOpen(
    context,
    () => showContextCard(
      context,
      width: 232,
      builder: (_) => _RoomMenu(roomId: roomId, host: host, row: context),
    ),
  );
}

/// Right-click on an entry of the dock, for [space]: the menu of its room.
/// "Other rooms" is no room, and can only be pinned.
Future<void> openSpaceMenu(BuildContext context, SpaceSummary space) {
  if (!space.isOther) return openRoomMenu(context, space.id);
  return whileRoomCardOpen(
    context,
    () => showContextCard(
      context,
      width: 232,
      builder: (_) => Consumer(
        builder: (context, ref, _) => ContextMenuCard(
          header: _MenuTitle(space.name),
          actions: [spacePinAction(ref, space.id)],
        ),
      ),
    ),
  );
}

class _MenuTitle extends StatelessWidget {
  const _MenuTitle(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
    child: EmojiText(
      name,
      style: context.text.timestamp,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _RoomMenu extends ConsumerWidget {
  const _RoomMenu({
    required this.roomId,
    required this.host,
    required this.row,
  });

  final String roomId;

  /// Where an action runs from; the card itself is closed by then.
  final BuildContext host;

  /// The room's entry, for what opens beside it. It may be gone by then.
  final BuildContext row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final room = roomToShow(ref.watch(clientProvider), roomId);
    if (room == null) return const SizedBox.shrink();
    final isSpace = room.isSpace;
    final noun = switch (room) {
      _ when room.isDirectChat => 'chat',
      _ when isSpace => 'space',
      _ when isGroupChat(room) => 'group',
      _ => 'room',
    };
    final address = room.canonicalAlias.isNotEmpty
        ? room.canonicalAlias
        : room.id;

    return ContextMenuCard(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MenuTitle(displaySafeName(room.shownName())),
          // A space holds no messages of its own to read or be notified
          // about.
          if (!isSpace) ...[
            ContextMenuRow(action: readStateAction(host, room)),
            const ContextDivider(),
            _NotifyChoice(roomId: roomId, host: host),
            const ContextDivider(),
          ],
        ],
      ),
      actions: [
        // Also for people: a group chat opens this menu, and so does a direct
        // chat when the other person is unknown (they left).
        if (!isSpace) ...[
          ...chatPinActions(ref, roomId, people: isPeopleChat(room)),
          kContextDivider,
        ],
        // A subspace stays with the space it is in.
        if (isSpace &&
            ref
                .watch(dockBlocksProvider)
                .items
                .any((block) => block[0].id == roomId)) ...[
          spacePinAction(ref, roomId),
          kContextDivider,
        ],
        if (!isSpace) ...roomListActions(host, room),
        // Not in a direct chat: a third person makes it something else.
        if (!room.isDirectChat && canInvite(room))
          CardAction(
            key: const Key('room_menu_invite'),
            label: l10n.inviteEllipsis,
            icon: Icons.person_add_alt,
            onTap: () => InvitePeopleDialog.show(
              host,
              roomId: roomId,
              roomName: displaySafeName(room.shownName()),
              isSpace: isSpace,
            ),
          ),
        CardAction(
          label: l10n.copyLink,
          icon: Icons.link,
          onTap: () async {
            final notices = Notices.maybeOf(host);
            await Clipboard.setData(
              ClipboardData(text: 'https://matrix.to/#/$address'),
            );
            notices?.done(l10n.linkCopied);
          },
        ),
        CardAction(
          key: const Key('room_menu_background'),
          label: l10n.chatBackground,
          icon: Icons.wallpaper_outlined,
          onTap: () {
            if (!host.mounted) return;
            showRoomBackgroundCard(
              host,
              row: row,
              id: roomId,
              name: displaySafeName(room.shownName()),
            );
          },
        ),
        // It lists the rooms to choose from.
        if (isSpace && knowsRooms(room.client) && canAddToSpace(room))
          CardAction(
            key: const Key('room_menu_add_rooms'),
            label: l10n.addExistingRooms2,
            icon: Icons.playlist_add,
            onTap: () => showAddExistingRooms(host, roomId),
          ),
        CardAction(
          key: const Key('room_menu_settings'),
          label: isSpace ? l10n.spaceSettings : l10n.settings2,
          icon: Icons.tune,
          onTap: () => RoomManageDialog.show(host, roomId),
        ),
        kContextDivider,
        CardAction(
          key: const Key('room_menu_leave'),
          label: l10n.leaveKindEllipsis(noun),
          icon: Icons.logout,
          danger: true,
          onTap: () async {
            // The card, and its ref with it, is gone once the confirmation
            // is up: keep hold of the providers themselves instead.
            final providers = ProviderScope.containerOf(context, listen: false);
            final confirmed = await confirmRoomChange(
              host,
              title: l10n.leaveThisKind(noun),
              body: room.isDirectChat
                  ? l10n.conversationStaysThemTheyCan
                  : l10n.staysWhereEverybodyElse,
              action: l10n.leave,
            );
            if (!confirmed || !host.mounted) return;
            final notices = Notices.maybeOf(host);
            try {
              await providers.read(roomAdminProvider).leave(roomId);
              if (isSpace &&
                  providers.read(selectedSpaceIdProvider) == roomId) {
                providers
                    .read(selectedSpaceIdProvider.notifier)
                    .select(kHomeSpaceId);
              }
            } catch (error) {
              notices?.failed(describeLeaveFailure(error));
            }
          },
        ),
      ],
    );
  }
}

/// The room's notification level, changed in place: the card stays open, so
/// the choice can be seen to have taken.
class _NotifyChoice extends ConsumerWidget {
  const _NotifyChoice({required this.roomId, required this.host});

  final String roomId;
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(roomNotifyLevelProvider(roomId));
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
            child: Text(l10n.notifyMeAbout, style: context.text.fieldLabel),
          ),
          SettingsChoice<RoomNotifyLevel>(
            key: const Key('room_menu_notify'),
            values: RoomNotifyLevel.values,
            selected: level,
            labelOf: (value) => value.label,
            onChanged: (value) async {
              final notices = Notices.maybeOf(host);
              try {
                await ref
                    .read(notificationRulesProvider)
                    .setRoomLevel(roomId, value);
              } catch (error) {
                notices?.failed(l10n.couldNotChangeNotifications(error));
              }
            },
          ),
          TimedMuteRow(roomId: roomId, host: host),
        ],
      ),
    );
  }
}

/// Runs [change], and reports a failure where the menu was opened from.
void _runRoomChange(BuildContext host, Future<void> Function() change) {
  final notices = Notices.maybeOf(host);
  change().catchError((Object error) {
    notices?.failed(l10n.couldNotChangeRoom(error));
  });
}

/// Marks the room read, or unread when there is nothing to read.
///
/// The first action of the room menu and of a direct chat's person menu: it
/// is the one used most, so it is not looked for further down.
CardAction readStateAction(BuildContext host, Room room) {
  final unread =
      room.notificationCount > 0 || room.hasNewMessages || room.markedUnread;
  return unread
      ? CardAction(
          key: const Key('room_menu_read'),
          label: l10n.markRead,
          icon: Icons.done_all,
          onTap: () => _runRoomChange(host, () => markRoomRead(room)),
        )
      : CardAction(
          key: const Key('room_menu_unread'),
          label: l10n.markUnread,
          icon: Icons.mark_chat_unread_outlined,
          onTap: () => _runRoomChange(host, () => room.markUnread(true)),
        );
}

/// Opening and placement of a room in your own list: what the room menu
/// and a direct chat's person menu both offer, so they cannot drift apart.
///
/// Built from the room as it is when the card opens. [host] is where a
/// failure is reported, since the card has closed by then.
List<CardAction> roomListActions(BuildContext host, Room room) {
  void run(Future<void> Function() change) => _runRoomChange(host, change);

  final placement = placementOf(room);
  final providers = ProviderScope.containerOf(host, listen: false);
  return [
    // A second chat beside the open one; Ctrl-click on the row does the same.
    // A phone shows one chat at a time.
    if (!isPhoneLayout(host))
      CardAction(
        key: const Key('room_menu_open_beside'),
        label: l10n.openBeside,
        icon: Icons.vertical_split_outlined,
        onTap: () =>
            providers.read(splitViewProvider.notifier).openBeside(room.id),
      ),
    // A window of its own; Shift-click on the row does the same. Where
    // there are no chat windows (macOS), the room opens beside instead.
    if (!kIsWeb)
      CardAction(
        key: const Key('room_menu_open_window'),
        label: l10n.openInNewWindow,
        icon: Icons.open_in_new,
        onTap: () => providers
            .read(chatWindowsProvider.notifier)
            .open(room.id, roomName: displaySafeName(room.shownName())),
      ),
    CardAction(
      key: const Key('room_menu_favourite'),
      label: placement == RoomPlacement.favourite
          ? l10n.removeFavourites
          : l10n.addFavourites,
      icon: placement == RoomPlacement.favourite
          ? Icons.star
          : Icons.star_outline,
      onTap: () => run(
        () => setRoomPlacement(
          room,
          placement == RoomPlacement.favourite
              ? RoomPlacement.normal
              : RoomPlacement.favourite,
        ),
      ),
    ),
    CardAction(
      key: const Key('room_menu_low_priority'),
      label: placement == RoomPlacement.lowPriority
          ? l10n.removeLowPriority
          : l10n.moveLowPriority,
      icon: placement == RoomPlacement.lowPriority
          ? Icons.arrow_upward
          : Icons.arrow_downward,
      onTap: () => run(
        () => setRoomPlacement(
          room,
          placement == RoomPlacement.lowPriority
              ? RoomPlacement.normal
              : RoomPlacement.lowPriority,
        ),
      ),
    ),
    kContextDivider,
  ];
}
