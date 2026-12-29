// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import 'room_list_item.dart';
import '../../l10n/l10n.dart';

/// Where a room sits in your own list: a favourite, an ordinary room, or low
/// priority.
///
/// Kept on the account rather than in this app (the `m.favourite` and
/// `m.lowpriority` room tags), so Element and every other client sorts the
/// same rooms the same way, and nobody else in the room can see it.
enum RoomPlacement {
  favourite,
  normal,
  lowPriority;

  const RoomPlacement();

  String get label => switch (this) {
    RoomPlacement.favourite => l10n.favourite,
    RoomPlacement.normal => l10n.normal,
    RoomPlacement.lowPriority => l10n.lowPriority,
  };
}

/// Files [room] under [placement].
///
/// The two tags exclude each other, as they do in Element: a room cannot be
/// both a favourite and low priority, so setting one removes the other.
Future<void> setRoomPlacement(Room room, RoomPlacement placement) async {
  final favourite = placement == RoomPlacement.favourite;
  final low = placement == RoomPlacement.lowPriority;
  if (room.isFavourite != favourite) await room.setFavourite(favourite);
  if (room.isLowPriority != low) await room.setLowPriority(low);
}

/// Which of the three a room is in. A room somebody tagged both ways in
/// another client counts as a favourite.
RoomPlacement placementOf(Room room) => room.isFavourite
    ? RoomPlacement.favourite
    : room.isLowPriority
    ? RoomPlacement.lowPriority
    : RoomPlacement.normal;

/// Marks [room] read: moves the read marker to its newest event and drops a
/// manual "unread" flag, which a receipt alone does not clear.
Future<void> markRoomRead(Room room) async {
  final last = room.lastEvent?.eventId;
  if (last != null) await room.setReadMarker(last, mRead: last);
  if (room.markedUnread) await room.markUnread(false);
}

/// A room list split into the three sections it is drawn in.
///
/// Each section keeps the order the list came in, so a space's own order
/// still holds inside its favourites.
@immutable
class RoomSections {
  const RoomSections({
    required this.favourites,
    required this.rooms,
    required this.lowPriority,
  });

  factory RoomSections.of(Iterable<RoomListItem> items) {
    final favourites = <RoomListItem>[];
    final rooms = <RoomListItem>[];
    final low = <RoomListItem>[];
    for (final item in items) {
      switch (item.placement) {
        case RoomPlacement.favourite:
          favourites.add(item);
        case RoomPlacement.normal:
          rooms.add(item);
        case RoomPlacement.lowPriority:
          low.add(item);
      }
    }
    return RoomSections(favourites: favourites, rooms: rooms, lowPriority: low);
  }

  final List<RoomListItem> favourites;
  final List<RoomListItem> rooms;
  final List<RoomListItem> lowPriority;

  /// Whether the list needs headings at all. Without favourites or low
  /// priority rooms it is drawn exactly as before.
  bool get isSplit => favourites.isNotEmpty || lowPriority.isNotEmpty;

  /// The list flattened for a `ListView.builder`: a [String] is a heading, a
  /// [RoomListItem] a row. [roomsTitle] heads the ordinary rooms; null leaves
  /// them without one. [first] are rows of another kind before those.
  List<Object> entries({String? roomsTitle, List<Object> first = const []}) => [
    if (favourites.isNotEmpty) ...[l10n.favourites, ...favourites],
    if (first.isNotEmpty || rooms.isNotEmpty) ...[
      ?roomsTitle,
      ...first,
      ...rooms,
    ],
    if (lowPriority.isNotEmpty) ...[l10n.lowPriority, ...lowPriority],
  ];
}
