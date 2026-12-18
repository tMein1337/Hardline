// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../theme/app_layout.dart';
import '../rooms/room_list_item.dart';
import '../rooms/room_list_provider.dart';
import '../rooms/room_tags.dart';
import '../spaces/space_list_provider.dart';
import '../spaces/space_summary.dart';
import 'floating/dock_entries_provider.dart';
import 'floating/pinned_dms.dart';
import 'selection_providers.dart';

/// The rooms of one rail or dock entry, in the order the list draws them.
typedef SpaceRooms = ({String spaceId, List<RoomListItem> rooms});

/// A room and the entry of the rail or dock to show it under.
typedef RoomPlace = ({String spaceId, String roomId});

/// [items] in the order the room list draws them: favourites, then the
/// ordinary rooms, then low priority.
List<RoomListItem> drawnOrder(List<RoomListItem> items) => [
  for (final entry in RoomSections.of(items).entries())
    if (entry is RoomListItem) entry,
];

/// The room [by] steps from [current] in [order], or null at either end.
///
/// With nothing open, a step down opens the first room and a step up the
/// last. A room that is not in [order] counts as nothing open.
String? stepRoom(List<String> order, String? current, int by) {
  if (order.isEmpty) return null;
  final at = current == null ? -1 : order.indexOf(current);
  if (at < 0) return by > 0 ? order.first : order.last;
  final next = at + by;
  if (next < 0 || next >= order.length) return null;
  return order[next];
}

/// The next unread room after [roomId] in [spaceId], going down ([by] > 0)
/// or up, through every entry of the rail or dock and back round to where it
/// started. Null when nothing else is unread.
///
/// A room filed under several entries is only visited once, under the first
/// one the search reaches, and the open room is never the answer.
RoomPlace? nextUnread(
  List<SpaceRooms> lists,
  String spaceId,
  String? roomId,
  int by,
) {
  if (lists.isEmpty) return null;
  var start = lists.indexWhere((l) => l.spaceId == spaceId);
  if (start < 0) start = 0;
  final here = lists[start];
  final at = roomId == null
      ? -1
      : here.rooms.indexWhere((room) => room.id == roomId);

  // The current list split at the open room, then every other list, then
  // the current one's rooms before the open one: the order a person reading
  // down the lists would meet them in.
  final forward = by > 0;
  final candidates = <(String, RoomListItem)>[];
  void add(String space, Iterable<RoomListItem> rooms) {
    for (final room in rooms) {
      candidates.add((space, room));
    }
  }

  final after = here.rooms.skip(at + 1);
  final before = at < 0 ? const <RoomListItem>[] : here.rooms.take(at);
  final others = [
    for (var i = 1; i < lists.length; i++)
      lists[(start + (forward ? i : -i) + lists.length) % lists.length],
  ];
  if (forward) {
    add(here.spaceId, after);
    for (final list in others) {
      add(list.spaceId, list.rooms);
    }
    add(here.spaceId, before);
  } else {
    add(here.spaceId, before.toList().reversed);
    for (final list in others) {
      add(list.spaceId, list.rooms.reversed);
    }
    add(here.spaceId, after.toList().reversed);
  }

  final seen = <String>{?roomId};
  for (final (space, room) in candidates) {
    if (!seen.add(room.id)) continue;
    if (room.hasUnread) return (spaceId: space, roomId: room.id);
  }
  return null;
}

/// The rooms of every entry of the rail (legacy) or dock (floating), in the
/// order they are drawn.
List<SpaceRooms> visibleRoomLists(T Function<T>(ProviderListenable<T>) read) {
  if (read(placementLayoutProvider).isFloating) {
    return [
      for (final entry in read(dockEntriesProvider).items)
        (spaceId: entry.id, rooms: _floatingDrawnOrder(read, entry.id)),
    ];
  }
  return [
    for (final space in read(spaceListProvider).items)
      (
        spaceId: space.id,
        rooms: drawnOrder(read(roomListProvider(space.id)).items),
      ),
  ];
}

/// A floating room card's rooms, top to bottom. Home draws the chats pinned
/// to its top first, and does not list them again below.
List<RoomListItem> _floatingDrawnOrder(
  T Function<T>(ProviderListenable<T>) read,
  String spaceId,
) {
  final listed = read(floatingRoomListProvider(spaceId)).items;
  if (spaceId != kHomeSpaceId) return drawnOrder(listed);
  final pinned = read(pinnedZoneDmsProvider(PinZone.top)).items;
  final pinnedIds = {for (final dm in pinned) dm.id};
  return [
    ...pinned,
    ...drawnOrder([
      for (final room in listed)
        if (!pinnedIds.contains(room.id)) room,
    ]),
  ];
}

/// Opens the room [by] places above or below the open one in the current
/// list. Returns whether there was one.
bool stepToRoom(WidgetRef ref, int by) {
  final spaceId = ref.read(selectedSpaceIdProvider);
  final lists = visibleRoomLists(ref.read);
  final here = lists.where((l) => l.spaceId == spaceId).firstOrNull;
  if (here == null) return false;
  final target = stepRoom(
    [for (final room in here.rooms) room.id],
    ref.read(selectedRoomIdProvider),
    by,
  );
  if (target == null) return false;
  ref
      .read(selectedRoomIdsProvider.notifier)
      .select(spaceId: spaceId, roomId: target);
  return true;
}

/// Opens the next unread room, switching the rail or dock to its entry.
/// Returns whether there was one.
bool stepToUnread(WidgetRef ref, int by) {
  final place = nextUnread(
    visibleRoomLists(ref.read),
    ref.read(selectedSpaceIdProvider),
    ref.read(selectedRoomIdProvider),
    by,
  );
  if (place == null) return false;
  ref.read(selectedSpaceIdProvider.notifier).select(place.spaceId);
  ref
      .read(selectedRoomIdsProvider.notifier)
      .select(spaceId: place.spaceId, roomId: place.roomId);
  return true;
}
