// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';

/// The rooms of the group chats made here, but for those the homeserver will
/// not have encrypted. They stay in it: see [startingGroupRoomsProvider].
class StartingGroups extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void add(String roomId) => state = {...state, roomId};

  void remove(String roomId) => state = {...state}..remove(roomId);
}

final startingGroupsProvider = NotifierProvider<StartingGroups, Set<String>>(
  StartingGroups.new,
);

/// The rooms of group chats not known to be encrypted yet, however long sync
/// takes to say so. Written in now, a message would go out in the clear.
final startingGroupRoomsProvider = Provider<Set<String>>((ref) {
  final groups = ref.watch(startingGroupsProvider);
  if (groups.isEmpty) return const {};
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  return {
    for (final roomId in groups)
      if (!(client.getRoomById(roomId)?.encrypted ?? false)) roomId,
  };
});
