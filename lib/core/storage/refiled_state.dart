// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

import '../matrix/group_chats.dart';

/// State that Hardline has the SDK read at the start, but did not always.
///
/// The SDK files an event by the `importantStateEvents` of the moment, so one
/// that came in before Hardline listed its type there would never be read at
/// the start. A type added to that list later belongs here too.
const kRefiledStateTypes = {kGroupChatType, EventTypes.RoomJoinRules};

/// Files the [kRefiledStateTypes] of a room with the state that is read at the
/// start, when the rest of its state is loaded and they were not.
///
/// For the browser's store: `HardlineStore` looks for all of them when it
/// opens, which IndexedDB has no quick way to.
mixin RefilesState on MatrixSdkDatabase {
  @override
  Future<List<Event>> getUnimportantRoomEventStatesForRoom(
    List<String> events,
    Room room,
  ) async {
    final states = await super.getUnimportantRoomEventStatesForRoom([
      // The SDK leaves out what is named here, as it should be elsewhere.
      for (final type in events)
        if (!kRefiledStateTypes.contains(type)) type,
    ], room);
    final kept = <Event>[];
    for (final state in states) {
      if (kRefiledStateTypes.contains(state.type)) {
        // Filed again since: what is left here is out of date, unless an older
        // version of Hardline has run in between.
        final filed = room.getState(state.type);
        if (filed != null &&
            !(filed is MatrixEvent &&
                filed.originServerTs.isBefore(state.originServerTs))) {
          continue;
        }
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
