// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../people/new_chat.dart';
import '../../core/matrix/room_capabilities.dart';
import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../activity/widgets/user_context_menu.dart';
import '../common/mx_avatar.dart';
import '../common/unread_badge.dart';
import '../home/home_prefs.dart';
import '../home/home_view.dart';
import '../rooms/directory/explore_rooms_card.dart';
import '../rooms/invites_provider.dart';
import '../rooms/room_list_item.dart';
import '../rooms/room_tags.dart';
import '../rooms/widgets/avatar_unread_mark.dart';
import '../rooms/widgets/invite_card.dart';
import '../rooms/widgets/room_list_tile.dart';
import '../rooms/widgets/room_menu.dart';
import '../search/search_card.dart';
import '../shell/floating/dock_entries_provider.dart';
import '../shell/floating/floating_card.dart';
import '../shell/floating/pinned_dms.dart';
import '../shell/selection_providers.dart';
import '../spaces/space_rail.dart';
import '../spaces/space_summary.dart';
import '../spaces/widgets/create_room_dialog.dart';
import '../spaces/widgets/join_space_dialog.dart';
import '../../l10n/l10n.dart';
import 'phone_layout.dart';
import 'phone_sheet.dart';
import 'still_backdrop.dart';
import 'push_ask_card.dart';

/// The Chats tab: the rooms of the space you are in, as one card, with the
/// search above it. The space's name at the top opens the spaces.
class PhoneChatsTab extends ConsumerWidget {
  const PhoneChatsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final spaceId = ref.watch(selectedSpaceIdProvider);
    final rooms = ref.watch(floatingRoomListProvider(spaceId)).items;
    final isHome = spaceId == kHomeSpaceId;
    final roomsTitle = isHome ? l10n.directMessages : l10n.rooms;
    final entries = RoomSections.of(rooms).entries(roomsTitle: roomsTitle);
    final pinned = ref.watch(pinnedDmsProvider);
    final invites =
        isHome &&
            ref.watch(
              homeLayoutProvider.select(
                (l) => l.hidden.contains(HomeCard.invites),
              ),
            )
        ? ref.watch(roomInvitesProvider).items
        : const <RoomInvite>[];
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Column(
      key: const Key('phone_chats'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: Row(
            children: [
              const Expanded(child: _SpaceButton()),
              _RoundButton(
                key: const Key('phone_explore'),
                icon: Icons.travel_explore,
                label: l10n.explorePublicRooms,
                onTap: () => showExploreRoomsCard(context),
              ),
              if (_canCreateIn(ref, spaceId))
                _RoundButton(
                  key: const Key('phone_new_room'),
                  icon: Icons.add,
                  label: switch (spaceId) {
                    kHomeSpaceId => l10n.newMessageOrRoom,
                    kOtherRoomsId => l10n.createRoom,
                    _ => l10n.createRoomSpace,
                  },
                  onTap: () => isHome
                      ? showNewChatMenu(context)
                      : CreateRoomDialog.show(
                          context,
                          kind: CreateKind.room,
                          parentSpaceId: spaceId.startsWith('@')
                              ? null
                              : spaceId,
                        ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Material(
            color: colors.inputBackground,
            shape: context.shapes.rounded(12),
            child: InkWell(
              key: const Key('phone_search'),
              customBorder: context.shapes.rounded(12),
              onTap: () => showSearchCard(context, ref),
              child: SizedBox(
                height: kPhoneTouchTarget,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Icon(Icons.search, size: 20, color: colors.textMuted),
                    const SizedBox(width: 8),
                    Text(
                      l10n.search,
                      style: context.text.inputText.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const PushAskCard(),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(8, 0, 8, bottom + 8),
            child: FloatingCard(
              plainBehind: ref.watch(plainBackdropProvider),
              child: ListView(
                key: const Key('phone_room_list'),
                padding: const EdgeInsets.symmetric(vertical: 6),
                children: [
                  // What the desktop opens a space on: everything in it,
                  // joined or not, and the way to join the rest.
                  if (!spaceId.startsWith('@'))
                    _OverviewRow(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PhoneSpaceOverview(spaceId: spaceId),
                        ),
                      ),
                    ),
                  for (final invite in invites)
                    InviteCard(key: ValueKey(invite.roomId), invite: invite),
                  if (entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        switch (spaceId) {
                          kHomeSpaceId => l10n.noDirectMessagesYet,
                          kOtherRoomsId => l10n.roomsBelongNoSpace,
                          _ => l10n.spaceHasNoRooms,
                        },
                        textAlign: TextAlign.center,
                        style: context.text.subtitle,
                      ),
                    ),
                  for (final entry in entries)
                    if (entry is String)
                      CardSectionTitle(entry, key: Key('room_section_$entry'))
                    else if (entry case final RoomListItem room)
                      RoomListTile(
                        room: room,
                        selected: false,
                        pinnedToDock: pinned.contains(room.id),
                        onTap: () => ref
                            .read(selectedRoomIdsProvider.notifier)
                            .select(spaceId: spaceId, roomId: room.id),
                      ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _OverviewRow extends StatelessWidget {
  const _OverviewRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const Key('phone_space_overview'),
          customBorder: context.shapes.row(),
          onTap: onTap,
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                const SizedBox(width: 8),
                Icon(
                  Icons.dashboard_outlined,
                  size: 24,
                  color: colors.textFaint,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(l10n.overview, style: context.text.channelName),
                ),
                Icon(Icons.chevron_right, size: 20, color: colors.textFaint),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A space's overview on a phone, as a page of its own. Opening a room from
/// it goes back to the chat, which the phone shows under this page.
class PhoneSpaceOverview extends ConsumerWidget {
  const PhoneSpaceOverview({super.key, required this.spaceId});

  final String spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // This page, not whatever is open over it: a sheet or a dialog on top
    // stays, and the page under it goes.
    void leave() {
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    }

    ref.listen(selectedRoomIdProvider, (_, roomId) {
      if (roomId != null) leave();
    });
    // A subspace opened from here: its list is under this page.
    ref.listen(selectedSpaceIdProvider, (_, selected) {
      if (selected != spaceId) leave();
    });
    final colors = context.colors;
    return Scaffold(
      key: const Key('phone_space_overview_page'),
      backgroundColor: colors.timelineBackground,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              key: const Key('phone_space_overview_back'),
              tooltip: l10n.back,
              onPressed: () => Navigator.of(context).maybePop(),
              constraints: const BoxConstraints.tightFor(
                width: kPhoneTouchTarget,
                height: kPhoneTouchTarget,
              ),
              padding: EdgeInsets.zero,
              iconSize: 20,
              color: colors.textMuted,
              icon: const Icon(Icons.arrow_back_ios_new),
            ),
          ),
          Expanded(child: HomeView(spaceId: spaceId)),
        ],
      ),
    );
  }
}

/// As on the desktop's room card: anywhere without a space always, inside
/// a space only when the new room could be added to it.
bool _canCreateIn(WidgetRef ref, String spaceId) {
  if (spaceId.startsWith('@')) return true;
  final space = ref.watch(clientProvider).getRoomById(spaceId);
  return space != null && canAddToSpace(space);
}

/// The space you are in, with how much waits in the others; a tap opens
/// the spaces.
class _SpaceButton extends ConsumerWidget {
  const _SpaceButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final spaceId = ref.watch(selectedSpaceIdProvider);
    final entries = ref.watch(dockEntriesProvider).items;
    // A subspace, opened from its parent's overview, has no dock entry.
    final space =
        entries.where((e) => e.id == spaceId).firstOrNull ??
        switch (ref.watch(clientProvider).getRoomById(spaceId)) {
          final room? => SpaceSummary.from(room),
          null => null,
        };
    final elsewhere = entries
        .where((e) => e.id != spaceId)
        .fold(0, (sum, e) => sum + e.highlightCount);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: const Key('phone_space_name'),
        customBorder: context.shapes.row(),
        onTap: () => showSpacesSheet(context),
        child: SizedBox(
          height: kPhoneTouchTarget,
          child: Row(
            children: [
              const SizedBox(width: 6),
              if (space != null) ...[
                SpaceGlyph(space: space, size: 28),
                const SizedBox(width: 10),
              ],
              Flexible(
                child: Text(
                  space?.name ?? l10n.home,
                  style: context.text.title.copyWith(
                    fontSize: context.text.sized(20),
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(Icons.expand_more, color: colors.textMuted),
              if (elsewhere > 0) ...[
                const SizedBox(width: 4),
                UnreadBadge(count: elsewhere),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A space's picture, or Home's and Other rooms' icon.
class SpaceGlyph extends StatelessWidget {
  const SpaceGlyph({super.key, required this.space, required this.size});

  final SpaceSummary space;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (space.isHome || space.isOther) {
      return SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: colors.listItemHover,
            shape: context.shapes.rounded(size * 0.3),
          ),
          child: Icon(
            space.isHome ? Icons.home_rounded : Icons.tag,
            size: size * 0.6,
            color: colors.textPrimary,
          ),
        ),
      );
    }
    return MxAvatar(
      name: space.name,
      seed: space.id,
      mxcUri: space.avatarMxc,
      size: size,
      borderRadius: BorderRadius.circular(size * 0.3),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onTap,
    tooltip: label,
    iconSize: 22,
    color: context.colors.textMuted,
    constraints: const BoxConstraints.tightFor(
      width: kPhoneTouchTarget,
      height: kPhoneTouchTarget,
    ),
    padding: EdgeInsets.zero,
    icon: Icon(icon),
  );
}

/// The spaces, in a sheet: a grid of four across instead of the dock. The
/// space you are in has a ring; a red count is mentions waiting there.
Future<void> showSpacesSheet(BuildContext context) =>
    showPhoneSheet<void>(context, builder: (_) => const _SpacesGrid());

class _SpacesGrid extends ConsumerWidget {
  const _SpacesGrid();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(dockEntriesProvider).items;
    final invites = ref.watch(spaceInvitesProvider).items;
    final selectedId = ref.watch(selectedSpaceIdProvider);
    // The direct chats pinned to the dock, right after Home, as in the dock.
    final pinnedDms = ref.watch(pinnedDockDmsProvider).items;
    final selectedRoomId = ref.watch(selectedRoomIdProvider);
    Widget spaceCell(SpaceSummary space) => _SpaceCell(
      space: space,
      selected: space.id == selectedId,
      onTap: () {
        Navigator.of(context).pop();
        final ids = ref.read(selectedSpaceIdProvider.notifier);
        ids.select(space.id);
        // A space opens on its list of rooms, not on whichever
        // chat was last open there: that is a tap away.
        ref.read(selectedRoomIdsProvider.notifier).clear(space.id);
      },
    );

    return Column(
      key: const Key('phone_spaces'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(l10n.spaces, style: context.text.title),
        ),
        Flexible(
          child: GridView.count(
            shrinkWrap: true,
            crossAxisCount: 4,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            childAspectRatio: 0.82,
            children: [
              for (final space in entries)
                if (space.isHome) spaceCell(space),
              for (final room in pinnedDms)
                _PinnedDmCell(
                  room: room,
                  selected:
                      selectedId == kHomeSpaceId && selectedRoomId == room.id,
                ),
              for (final space in entries)
                if (!space.isHome) spaceCell(space),
              for (final invite in invites)
                Center(child: SpaceInviteButton(invite: invite)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            spacing: 10,
            children: [
              Expanded(
                child: _SheetButton(
                  key: const Key('phone_join_space'),
                  icon: Icons.travel_explore,
                  label: l10n.joinSpace2,
                  onTap: () {
                    Navigator.of(context).pop();
                    JoinSpaceDialog.show(context);
                  },
                ),
              ),
              Expanded(
                child: _SheetButton(
                  key: const Key('phone_create_space'),
                  icon: Icons.add,
                  label: l10n.createSpace,
                  onTap: () {
                    Navigator.of(context).pop();
                    CreateRoomDialog.show(context, kind: CreateKind.space);
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SpaceCell extends StatelessWidget {
  const _SpaceCell({
    required this.space,
    required this.selected,
    required this.onTap,
  });

  final SpaceSummary space;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const size = 56.0;
    return InkWell(
      key: Key('phone_space_${space.id}'),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      onLongPress: space.isHome || space.isOther
          ? null
          // The dock's right-click menu, as a sheet over this one.
          : () => openRoomMenu(context, space.id),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: ShapeDecoration(
                  shape: context.shapes.rounded(
                    size * 0.3 + 3,
                    BorderSide(
                      // A plain ring, not the accent: the accent already
                      // means "unread" and "invited" in the dock.
                      color: selected ? colors.textHeader : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
                child: SpaceGlyph(space: space, size: size),
              ),
              if (space.highlightCount > 0)
                Positioned(
                  right: -4,
                  top: -4,
                  child: UnreadBadge(count: space.highlightCount),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            space.name,
            style: context.text.timestamp.copyWith(
              color: selected ? colors.textHeader : colors.textPrimary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// A direct chat pinned to the dock, in the spaces sheet: a tap opens it,
/// holding it opens the person, where it is unpinned.
class _PinnedDmCell extends ConsumerWidget {
  const _PinnedDmCell({required this.room, required this.selected});

  final RoomListItem room;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    const size = 56.0;
    return InkWell(
      key: Key('phone_pinned_dm_${room.id}'),
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        Navigator.of(context).pop();
        ref.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
        ref
            .read(selectedRoomIdsProvider.notifier)
            .select(spaceId: kHomeSpaceId, roomId: room.id);
      },
      onLongPress: () {
        final userId = room.directUserId;
        if (userId == null) {
          openRoomMenu(context, room.id);
          return;
        }
        UserContextMenu.show(
          context,
          userId: userId,
          displayName: room.name,
          avatarMxc: room.avatarMxc,
          roomId: room.id,
        );
      },
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: ShapeDecoration(
                  shape: context.shapes
                      .avatar(size + 6)
                      .copyWith(
                        side: BorderSide(
                          color: selected
                              ? colors.textHeader
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                ),
                child: MxAvatar(
                  name: room.name,
                  seed: room.id,
                  mxcUri: room.avatarMxc,
                  size: size,
                ),
              ),
              AvatarUnreadMark(
                room: room,
                badge: const Offset(-4, -4),
                dot: const Offset(3, 2),
                surface: colors.floatingSurface,
                ringedBadge: false,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            room.name,
            style: context.text.timestamp.copyWith(
              color: selected || room.hasUnread
                  ? colors.textHeader
                  : colors.textPrimary,
              fontWeight: room.hasUnread ? FontWeight.w700 : null,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: colors.listItemHover,
      shape: context.shapes.rounded(12),
      child: InkWell(
        customBorder: context.shapes.rounded(12),
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: colors.textPrimary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  style: context.text.username,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
