// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/hardline_client.dart';
import '../../core/matrix/group_chats.dart';
import '../../core/matrix/space_children.dart';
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

  void select({required String spaceId, required String roomId}) {
    state = {...state, spaceId: roomId};
    ref.read(roomsOpenedProvider.notifier).add();
  }

  /// [select] for a room that was on screen already and only changes sides:
  /// nobody opened it.
  void move({required String spaceId, required String roomId}) =>
      state = {...state, spaceId: roomId};

  /// Puts [to] wherever [from] is open, or nothing.
  void replace(String from, String? to) => state = {
    for (final MapEntry(:key, :value) in state.entries)
      if (value != from) key: value else key: ?to,
  };

  /// Called when a room disappears (left, or removed from the space).
  void clear(String spaceId) => state = {...state}..remove(spaceId);

  /// Called when a room moves into the second pane: no space opens it in the
  /// first any more.
  void forget(String roomId) =>
      state = {...state}..removeWhere((_, open) => open == roomId);
}

final selectedRoomIdsProvider =
    NotifierProvider<SelectedRoomIds, Map<String, String>>(SelectedRoomIds.new);

/// The room currently open, or null if none is selected in this space.
final selectedRoomIdProvider = Provider<String?>((ref) {
  final spaceId = ref.watch(selectedSpaceIdProvider);
  return ref.watch(selectedRoomIdsProvider)[spaceId];
});

/// What stands in for the room id of a direct chat with [userId] that is still
/// being made (`people/starting_chats.dart`). Real ones start with `!`.
String startingChatId(String userId) => '$_startingPrefix$userId';

const _startingPrefix = 'starting:';

bool isStartingChat(String? roomId) =>
    roomId?.startsWith(_startingPrefix) ?? false;

/// Which entry of the dock holds [roomId].
///
/// Direct and group chats sit under Home wherever they are filed; the remaining
/// space-less rooms get an entry of their own.
String placeOfRoom(Client client, String roomId) {
  if (isStartingChat(roomId)) return kHomeSpaceId;
  final room = roomToShow(client, roomId);
  if (room != null && isPeopleChat(room)) return kHomeSpaceId;
  return spaceIdOfRoom(client, roomId) ?? kOtherRoomsId;
}

/// How often a room was selected, also when it already was.
///
/// For a page over the whole window, which has to make way for the room even
/// when no selection changes.
final roomsOpenedProvider = NotifierProvider<RoomsOpened, int>(RoomsOpened.new);

class RoomsOpened extends Notifier<int> {
  @override
  int build() => 0;

  void add() => state++;
}
