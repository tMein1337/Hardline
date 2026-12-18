// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/room_buckets.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../core/util/snapshot_list.dart';
import '../../rooms/room_list_item.dart';
import '../../rooms/room_list_provider.dart';
import '../../spaces/space_list_provider.dart';
import '../../spaces/space_summary.dart';
import 'pinned_dms.dart';

/// The entries of the floating layouts' spaces dock.
///
/// Home, then "Other rooms" when there are any, then the same spaces the
/// legacy rail shows. Home counts only direct chats here, because that is all
/// it lists; the space-less rooms are counted on "Other rooms" instead.
final dockEntriesProvider = Provider<ListSnapshot<SpaceSummary>>((ref) {
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  final spaces = ref.watch(spaceListProvider).items;

  final direct = directRooms(client);
  final other = otherRooms(client);

  return ListSnapshot([
    SpaceSummary.home(
      notificationCount: _sum(direct, (r) => r.notificationCount),
      highlightCount: _sum(direct, (r) => r.highlightCount),
    ),
    if (other.isNotEmpty)
      SpaceSummary.other(
        notificationCount: _sum(other, (r) => r.notificationCount),
        highlightCount: _sum(other, (r) => r.highlightCount),
      ),
    for (final space in spaces)
      if (!space.isHome) space,
  ]);
});

/// The rooms the room card lists for the dock entry [spaceId].
///
/// Home lists every direct chat; everything else is what the legacy column
/// would show for the same id.
final floatingRoomListProvider = Provider.family((ref, String spaceId) {
  return ref.watch(
    roomListProvider(spaceId == kHomeSpaceId ? kDirectRoomsId : spaceId),
  );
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
