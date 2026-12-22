// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/matrix/room_capabilities.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../common/unread_badge.dart';
import '../../rooms/invites_provider.dart';
import '../../rooms/room_list_item.dart';
import '../../rooms/room_tags.dart';
import '../../rooms/widgets/invite_card.dart';
import '../../rooms/widgets/room_list_tile.dart';
import '../../spaces/space_summary.dart';
import '../../spaces/widgets/create_room_dialog.dart';
import '../../voice/join_voice_action.dart';
import '../../rooms/directory/explore_rooms_card.dart';
import '../../voice/voice_participants_provider.dart';
import '../../voice/voice_prefs_controller.dart';
import '../../voice/widgets/voice_channel_participants.dart';
import '../../voice/widgets/voice_status_footer.dart';
import '../selection_providers.dart';
import '../split_view.dart';
import 'dock_entries_provider.dart';
import 'first_start_tour.dart';
import 'floating_card.dart';
import '../../home/home_prefs.dart';
import 'dm_drag.dart';
import 'pin_zones.dart';
import 'pinned_dms.dart';
import 'shell_prefs.dart';
import 'user_card.dart';
import '../../hotkeys/hotkey_keys.dart';
import '../../search/search_card.dart';
import '../../search/search_prefs.dart';
import '../../../l10n/l10n.dart';

/// Width of the room card.
/// The room card's default width; it can be dragged wider or narrower.
const kRoomCardWidth = kDefaultRoomCardWidth;

/// The rooms of the selected dock entry, in a card.
///
/// The header names the space. Clicking it opens the dock and keeps it open;
/// while the dock is hidden the header also shows the space's icon and how
/// many unread messages wait in all the other entries, so nothing is missed
/// with the dock away.
class RoomCard extends ConsumerWidget {
  const RoomCard({
    super.key,
    required this.dockHidden,
    required this.onSpaceName,
    required this.userInside,
  });

  final bool dockHidden;
  final VoidCallback onSpaceName;

  /// Simple keeps the account at the bottom of this card.
  final bool userInside;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spaceId = ref.watch(selectedSpaceIdProvider);
    final isHome = spaceId == kHomeSpaceId;
    // Only those the top zone can show; any other stays in the list.
    final pinnedTop = isHome
        ? {
            for (final dm
                in ref.watch(pinnedZoneDmsProvider(PinZone.top)).items)
              dm.id,
          }
        : const <String>{};
    // Chats pinned to the top of Home are not listed a second time.
    final rooms = [
      for (final room in ref.watch(floatingRoomListProvider(spaceId)).items)
        if (!pinnedTop.contains(room.id)) room,
    ];
    final roomsTitle = spaceId == kHomeSpaceId
        ? l10n.directMessages
        : l10n.rooms;
    // Favourites above, low priority below, each under its own heading.
    final entries = RoomSections.of(rooms).entries(roomsTitle: roomsTitle);
    final selectedRoomId = ref.watch(selectedRoomIdProvider);
    // With two chats side by side, both rows are marked.
    final visible = ref.watch(visibleRoomIdsProvider);
    final doubleClickToJoin = ref.watch(
      voicePrefsProvider.select((prefs) => prefs.doubleClickToJoin),
    );
    final pinnedToDock = ref.watch(pinnedDmsProvider);

    return FloatingCard(
      child: SizedBox(
        width: ref.watch(shellPrefsProvider.select((p) => p.roomCardWidth)),
        child: Column(
          children: [
            _RoomCardHeader(
              spaceId: spaceId,
              dockHidden: dockHidden,
              onSpaceName: onSpaceName,
            ),
            // "Other rooms" is a list, not a space: it has no overview.
            if (spaceId != kOtherRoomsId)
              _OverviewRow(spaceId: spaceId, selected: selectedRoomId == null),
            if (isHome) ...[
              // Home lists them in a card of its own, unless that is hidden.
              if (ref.watch(
                homeLayoutProvider.select(
                  (l) => l.hidden.contains(HomeCard.invites),
                ),
              ))
                for (final invite in ref.watch(roomInvitesProvider).items)
                  InviteCard(key: ValueKey(invite.roomId), invite: invite),
              const TopPinZone(),
            ],
            if (entries.isEmpty &&
                isHome &&
                ref.watch(pinnedZoneDmsProvider(PinZone.top)).items.isNotEmpty)
              const Spacer()
            else if (entries.isEmpty) ...[
              CardSectionTitle(roomsTitle),
              Expanded(child: _EmptyRooms(spaceId: spaceId)),
            ] else
              Expanded(
                child: ListView.builder(
                  key: const Key('room_card_list'),
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: entries.length,
                  // The rooms change places by latest activity; a menu open
                  // on one of them has to stay with it.
                  findChildIndexCallback: (key) {
                    final index = entries.indexWhere(
                      (entry) =>
                          entry is RoomListItem &&
                          key == Key('room_entry_${entry.id}'),
                    );
                    return index < 0 ? null : index;
                  },
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    if (entry is String) {
                      return CardSectionTitle(
                        entry,
                        key: Key('room_section_$entry'),
                      );
                    }
                    final room = entry as RoomListItem;
                    final tile = RoomListTile(
                      room: room,
                      selected: visible.contains(room.id),
                      pinnedToDock: pinnedToDock.contains(room.id),
                      onTap: () => pickRoomFromList(
                        ref,
                        spaceId: spaceId,
                        roomId: room.id,
                      ),
                      // Only bound when it does something, or every tap
                      // waits for it.
                      onDoubleTap:
                          doubleClickToJoin &&
                              ref
                                  .watch(voiceParticipantsProvider(room.id))
                                  .isNotEmpty
                          ? () => joinVoiceCall(
                              context,
                              room.id,
                              room.voiceJoinability,
                            )
                          : null,
                    );
                    return Column(
                      key: Key('room_entry_${room.id}'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // A direct chat can be dragged into a pin zone.
                        if (room.isDirect)
                          DmDraggable(
                            key: Key('room_drag_${room.id}'),
                            data: DmDragData.of(room),
                            child: tile,
                          )
                        else
                          tile,
                        VoiceChannelParticipants(roomId: room.id),
                      ],
                    );
                  },
                ),
              ),
            const VoiceStatusFooter(),
            if (userInside) const UserCard(),
          ],
        ),
      ),
    );
  }
}

/// Back to the overview: Home's cards, or the rooms in a space.
class _OverviewRow extends ConsumerWidget {
  const _OverviewRow({required this.spaceId, required this.selected});

  final String spaceId;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    return Hoverable(
      key: const Key('room_card_overview'),
      onTap: () => ref.read(selectedRoomIdsProvider.notifier).clear(spaceId),
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        margin: const EdgeInsets.fromLTRB(6, 6, 6, 0),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: ShapeDecoration(
          color: selected
              ? colors.cardSelected
              : (hovered ? colors.listItemHover : null),
          shape: context.shapes.row(),
        ),
        child: Row(
          children: [
            Icon(
              Icons.dashboard_outlined,
              size: 18,
              color: selected ? colors.textHeader : colors.textMuted,
            ),
            const SizedBox(width: 10),
            Text(
              l10n.overview,
              style: context.text.username.copyWith(
                fontSize: context.text.sized(13),
                color: selected ? colors.textHeader : colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoomCardHeader extends ConsumerWidget {
  const _RoomCardHeader({
    required this.spaceId,
    required this.dockHidden,
    required this.onSpaceName,
  });

  final String spaceId;
  final bool dockHidden;
  final VoidCallback onSpaceName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final entries = ref.watch(dockEntriesProvider).items;
    final space = entries.where((e) => e.id == spaceId).firstOrNull;
    final name = space?.name ?? l10n.home;
    final elsewhere = entries
        .where((e) => e.id != spaceId)
        .fold(0, (sum, e) => sum + e.notificationCount);

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
      child: Row(
        children: [
          Expanded(
            child: TourTarget(
              step: TourStep.spaces,
              child: Hoverable(
                key: const Key('room_card_space_name'),
                onTap: onSpaceName,
                builder: (context, hovered) => AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: ShapeDecoration(
                    color: hovered ? colors.listItemHover : null,
                    shape: shapes.row(),
                  ),
                  child: Row(
                    children: [
                      if (dockHidden && space != null) ...[
                        _SpaceGlyph(space: space),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          name,
                          style: context.text.title.copyWith(
                            fontSize: context.text.sized(16),
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (dockHidden && elsewhere > 0) ...[
                        const SizedBox(width: 8),
                        AppTooltip(
                          message: l10n.unreadOtherSpaces,
                          child: UnreadBadge(count: elsewhere),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          TourTarget(
            step: TourStep.jump,
            child: CardIconButton(
              key: const Key('room_card_search'),
              icon: Icons.search,
              tooltip: l10n.searchSearchEverywhere(
                hotkeyLabel(
                  ref.watch(appHotkeysProvider)[AppHotkey.searchEverywhere]!,
                ),
              ),
              onTap: () => showSearchCard(context, ref),
            ),
          ),
          CardIconButton(
            key: const Key('room_card_explore'),
            icon: Icons.travel_explore,
            tooltip: l10n.explorePublicRooms,
            onTap: () => showExploreRoomsCard(context),
          ),
          if (_canCreateHere(ref))
            CardIconButton(
              icon: Icons.add,
              tooltip: spaceId == kHomeSpaceId || spaceId == kOtherRoomsId
                  ? l10n.createRoom
                  : l10n.createRoomSpace,
              onTap: () => CreateRoomDialog.show(
                context,
                kind: CreateKind.room,
                parentSpaceId: spaceId.startsWith('@') ? null : spaceId,
              ),
            ),
        ],
      ),
    );
  }

  /// Anywhere without a space always, inside a space only when the new room
  /// could be added to it.
  bool _canCreateHere(WidgetRef ref) {
    if (spaceId.startsWith('@')) return true;
    final space = ref.watch(clientProvider).getRoomById(spaceId);
    return space != null && canAddToSpace(space);
  }
}

class _SpaceGlyph extends StatelessWidget {
  const _SpaceGlyph({required this.space});

  final SpaceSummary space;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (space.isHome || space.isOther) {
      return Icon(
        space.isHome ? Icons.home_rounded : Icons.tag,
        size: 18,
        color: colors.textMuted,
      );
    }
    return MxAvatar(
      name: space.name,
      seed: space.id,
      mxcUri: space.avatarMxc,
      size: 22,
      borderRadius: BorderRadius.circular(6),
    );
  }
}

class _EmptyRooms extends StatelessWidget {
  const _EmptyRooms({required this.spaceId});

  final String spaceId;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Text(
        switch (spaceId) {
          kHomeSpaceId => l10n.noDirectMessagesYet,
          kOtherRoomsId => l10n.roomsBelongNoSpace,
          _ => l10n.spaceHasNoRooms,
        },
        textAlign: TextAlign.center,
        style: context.text.subtitle,
      ),
    );
  }
}
