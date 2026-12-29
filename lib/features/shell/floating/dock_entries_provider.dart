// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/room_buckets.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../core/util/snapshot_list.dart';
import '../../people/starting_chats.dart';
import '../../rooms/room_list_item.dart';
import '../../rooms/room_list_provider.dart';
import '../../spaces/space_list_provider.dart';
import '../../spaces/space_summary.dart';
import 'pinned_dms.dart';
import 'space_order.dart';

/// A space at the top level of the dock, with those of its subspaces that
/// show beneath it. They move together.
typedef DockBlock = ListSnapshot<SpaceSummary>;

/// Something pinned to the dock: a direct chat, or a space.
typedef DockPin = ({String id, RoomListItem? chat, DockBlock? block});

/// Every space of the dock but Home, pinned or not, in the order somebody
/// dragged them into. "Other rooms" is one of them when there are any, and
/// comes first until it is moved.
final dockBlocksProvider = Provider<ListSnapshot<DockBlock>>((ref) {
  ref.watch(matrixTickProvider);
  final other = otherRooms(ref.watch(clientProvider));
  final blocks = <List<SpaceSummary>>[
    if (other.isNotEmpty)
      [
        SpaceSummary.other(
          notificationCount: _sum(other, (r) => r.notificationCount),
          highlightCount: _sum(other, (r) => r.highlightCount),
        ),
      ],
  ];
  for (final space in ref.watch(spaceListProvider).items) {
    if (space.isHome) continue;
    space.depth > 0 ? blocks.last.add(space) : blocks.add([space]);
  }
  return ListSnapshot([
    for (final block in arranged(
      blocks,
      ref.watch(spaceOrderProvider),
      (block) => block.first.id,
    ))
      ListSnapshot(block),
  ]);
});

/// What is pinned to the dock and still exists, in its order there.
final dockPinsProvider = Provider<ListSnapshot<DockPin>>((ref) {
  final chats = {
    for (final chat in ref.watch(pinnedDockDmsProvider).items) chat.id: chat,
  };
  final blocks = {
    for (final block in ref.watch(dockBlocksProvider).items) block[0].id: block,
  };
  return ListSnapshot([
    for (final id in ref.watch(pinnedDmsProvider))
      if (chats[id] != null || blocks[id] != null)
        (id: id, chat: chats[id], block: chats[id] == null ? blocks[id] : null),
  ]);
});

/// The spaces below the dock's pin zone: those that are not pinned.
final dockSpacesProvider = Provider<ListSnapshot<DockBlock>>((ref) {
  final pinned = ref.watch(pinnedDmsProvider).toSet();
  return ListSnapshot([
    for (final block in ref.watch(dockBlocksProvider).items)
      if (!pinned.contains(block[0].id)) block,
  ]);
});

/// The entries of the spaces dock, top to bottom.
///
/// Home, then the spaces pinned to the dock, then the others, a selected
/// space's subspaces beneath it. Home counts only direct chats here,
/// because that is all it lists; the space-less rooms are counted on "Other
/// rooms" instead.
final dockEntriesProvider = Provider<ListSnapshot<SpaceSummary>>((ref) {
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  final direct = directRooms(client);

  return ListSnapshot([
    SpaceSummary.home(
      notificationCount: _sum(direct, (r) => r.notificationCount),
      highlightCount: _sum(direct, (r) => r.highlightCount),
    ),
    for (final pin in ref.watch(dockPinsProvider).items) ...?pin.block?.items,
    for (final block in ref.watch(dockSpacesProvider).items) ...block.items,
  ]);
});

/// The rooms the room card lists for the dock entry [spaceId].
///
/// Home lists every direct chat; everything else is the room list of the
/// same id. A chat still being made has a row of its own.
final floatingRoomListProvider = Provider.family((ref, String spaceId) {
  final rooms = ref.watch(
    roomListProvider(spaceId == kHomeSpaceId ? kDirectRoomsId : spaceId),
  );
  final starting = ref.watch(startingRoomsProvider);
  if (!rooms.items.any((room) => starting.containsKey(room.id))) return rooms;
  return ListSnapshot([
    for (final room in rooms.items)
      if (!starting.containsKey(room.id)) room,
  ]);
});

/// The direct chats pinned to [zone] that still exist, in their order there.
final pinnedZoneDmsProvider =
    Provider.family<ListSnapshot<RoomListItem>, PinZone>((ref, zone) {
      final pinned = ref.watch(pinsOf(zone));
      if (pinned.isEmpty) return const ListSnapshot.empty();
      final byId = {
        for (final room in ref.watch(roomListProvider(kDirectRoomsId)).items)
          room.id: room,
      };
      return ListSnapshot([for (final id in pinned) ?byId[id]]);
    });

/// The direct chats pinned to the dock that still exist.
final pinnedDockDmsProvider = Provider<ListSnapshot<RoomListItem>>(
  (ref) => ref.watch(pinnedZoneDmsProvider(PinZone.dock)),
);

int _sum(Iterable<Room> rooms, int Function(Room) selector) =>
    rooms.fold(0, (total, room) => total + selector(room));
