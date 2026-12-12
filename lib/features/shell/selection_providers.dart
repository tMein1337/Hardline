// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/space_children.dart';
import '../../theme/app_layout.dart';
import '../spaces/space_summary.dart';

/// Which space the rail has selected.
class SelectedSpaceId extends Notifier<String> {
  @override
  String build() => kHomeSpaceId;

  void select(String spaceId) => state = spaceId;
}

final selectedSpaceIdProvider = NotifierProvider<SelectedSpaceId, String>(
  SelectedSpaceId.new,
);

/// Remembers the open room per space, so switching away and back returns to
/// where you were.
class SelectedRoomIds extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void select({required String spaceId, required String roomId}) =>
      state = {...state, spaceId: roomId};

  /// Called when a room disappears (left, or removed from the space).
  void clear(String spaceId) => state = {...state}..remove(spaceId);
}

final selectedRoomIdsProvider =
    NotifierProvider<SelectedRoomIds, Map<String, String>>(SelectedRoomIds.new);

/// The room currently open, or null if none is selected in this space.
final selectedRoomIdProvider = Provider<String?>((ref) {
  final spaceId = ref.watch(selectedSpaceIdProvider);
  return ref.watch(selectedRoomIdsProvider)[spaceId];
});

/// Which entry of the rail or dock holds [roomId] in [layout].
///
/// The legacy rail files everything without a space under Home. The floating
/// layouts keep direct chats under Home wherever they are filed, and give the
/// remaining space-less rooms an entry of their own.
String placeOfRoom(Client client, String roomId, AppLayout layout) {
  if (layout.isFloating) {
    final room = client.getRoomById(roomId);
    if (room != null && room.isDirectChat) return kHomeSpaceId;
    return spaceIdOfRoom(client, roomId) ?? kOtherRoomsId;
  }
  return spaceIdOfRoom(client, roomId) ?? kHomeSpaceId;
}
