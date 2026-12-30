// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';

/// A group chat asked for: by which account, and the rooms it was in before.
typedef AskedGroup = ({String? account, Set<String> before});

/// The group chats being made here.
@immutable
class StartingGroups {
  const StartingGroups({
    this.asked = const [],
    this.made = const {},
    this.plain = const {},
  });

  /// Those the homeserver has not answered for. The room may come down sync
  /// before the answer does, or although that got lost.
  final List<AskedGroup> asked;

  /// The rooms made. They stay in it, see [startingGroupRoomsProvider].
  final Set<String> made;

  /// Those of them the homeserver will not have encrypted.
  final Set<String> plain;
}

class StartingGroupsNotifier extends Notifier<StartingGroups> {
  @override
  StartingGroups build() => const StartingGroups();

  AskedGroup ask(Client client) {
    final group = (
      account: client.userID,
      before: {for (final room in client.rooms) room.id},
    );
    _set(asked: [...state.asked, group]);
    return group;
  }

  /// The homeserver made [roomId] for [group].
  void made(AskedGroup group, String roomId) =>
      _set(asked: _without(group), made: {...state.made, roomId});

  /// The homeserver made nothing for [group].
  void refused(AskedGroup group) => _set(asked: _without(group));

  void plain(String roomId) => _set(plain: {...state.plain, roomId});

  List<AskedGroup> _without(AskedGroup group) => [
    for (final other in state.asked)
      if (!identical(other.before, group.before)) other,
  ];

  void _set({List<AskedGroup>? asked, Set<String>? made, Set<String>? plain}) =>
      state = StartingGroups(
        asked: asked ?? state.asked,
        made: made ?? state.made,
        plain: plain ?? state.plain,
      );
}

final startingGroupsProvider =
    NotifierProvider<StartingGroupsNotifier, StartingGroups>(
      StartingGroupsNotifier.new,
    );

/// The rooms of group chats not known to be encrypted yet, however long sync
/// takes to say so. Written in now, a message would go out in the clear.
final startingGroupRoomsProvider = Provider<Set<String>>((ref) {
  final groups = ref.watch(startingGroupsProvider);
  if (groups.asked.isEmpty && groups.made.isEmpty) return const {};
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  final asked = [
    for (final group in groups.asked)
      if (group.account == client.userID) group,
  ];
  return {
    for (final roomId in groups.made)
      if (!groups.plain.contains(roomId) &&
          !(client.getRoomById(roomId)?.encrypted ?? false))
        roomId,
    if (asked.isNotEmpty)
      for (final room in client.rooms)
        if (!room.encrypted &&
            !groups.plain.contains(room.id) &&
            asked.any((group) => !group.before.contains(room.id)) &&
            isGroupChat(room) &&
            room.getState(EventTypes.RoomCreate)?.senderId == client.userID)
          room.id,
  };
});
