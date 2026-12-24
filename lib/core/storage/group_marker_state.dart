// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

import '../matrix/group_chats.dart';

/// Files a group chat's marker with the state that is read at the start, when
/// its room is opened and it was not.
///
/// The SDK files an event by the `importantStateEvents` of the moment, so one
/// that came in before Hardline listed the marker there would never be read.
/// For the browser's store: `HardlineStore` looks for all of them when it
/// opens, which IndexedDB has no quick way to.
mixin RefilesGroupMarkers on MatrixSdkDatabase {
  @override
  Future<List<Event>> getUnimportantRoomEventStatesForRoom(
    List<String> events,
    Room room,
  ) async {
    final states = await super.getUnimportantRoomEventStatesForRoom([
      // The SDK leaves out what is named here, as it should be elsewhere.
      for (final type in events)
        if (type != kGroupChatType) type,
    ], room);
    // Filed again since: what is left here is out of date.
    final filed = room.getState(kGroupChatType) != null;
    final kept = <Event>[];
    for (final state in states) {
      if (state.type == kGroupChatType) {
        if (filed) continue;
        await storeEventUpdate(
          room.id,
          state,
          EventUpdateType.state,
          room.client,
        );
      }
      kept.add(state);
    }
    return kept;
  }
}
