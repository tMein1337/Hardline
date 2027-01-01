// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/hardline_client.dart';
import '../../core/matrix/group_chats.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';

/// A group chat, or another room that is to be encrypted, asked for: by which account, the rooms it was in before, and
/// the id it carries under [kGroupRequestKey].
///
/// Some time after the answer was [lost], only that id tells its room.
typedef AskedGroup = ({
  bool isGroup,
  String? account,
  Set<String> before,
  String request,
  DateTime? lost,
});

/// Tells the room whose answer was lost, or is not there yet: in the marker of
/// a group chat.
const kGroupRequestKey = 'request';

/// The same in what any other room is created with.
const kRoomRequestKey = 'io.hardline.request';

/// Whether [room] was made for [group].
bool _isFor(Room room, AskedGroup group) =>
    room.getState(kGroupChatType)?.content[kGroupRequestKey] == group.request ||
    room.getState(EventTypes.RoomCreate)?.content[kRoomRequestKey] ==
        group.request;

/// Whether [room] may be made for [group]: sync may bring it before the marker.
bool _mayBeFor(Room room, AskedGroup group) =>
    _isFor(room, group) ||
    // Any other room has the id from the start.
    group.isGroup &&
        room.getState(EventTypes.RoomCreate)?.content[kRoomRequestKey] ==
            null &&
        (group.lost == null ||
            DateTime.now().difference(group.lost!) <
                const Duration(minutes: 1)) &&
        !room.isSpace &&
        !group.before.contains(room.id) &&
        group.account == room.client.userID &&
        room.getState(kGroupChatType) == null &&
        room.getState(EventTypes.RoomCreate)?.senderId == room.client.userID;

/// The group chats being made here, and the other rooms to be encrypted.
@immutable
class StartingGroups {
  const StartingGroups({
    this.asked = const [],
    this.made = const {},
    this.plain = const {},
  });

  /// Those the homeserver has not answered for.
  final List<AskedGroup> asked;

  /// The rooms made. They stay in it, see [startingGroupRoomsProvider].
  final Set<String> made;

  /// Those of them the homeserver will not have encrypted.
  final Set<String> plain;
}

/// The client of [account] when it next syncs, which it only does while that
/// account is active. Null when Hardline is closing.
Future<Client?> syncedClient(
  ProviderContainer providers,
  String? account,
) async {
  while (true) {
    final switched = Completer<void>();
    final ProviderSubscription<Client> switches;
    final Client client;
    try {
      switches = providers.listen(clientProvider, (_, _) {
        if (!switched.isCompleted) switched.complete();
      });
      client = switches.read();
    } catch (_) {
      return null;
    }
    try {
      await Future.any([client.onSync.stream.first, switched.future]);
    } catch (_) {
      await switched.future;
    } finally {
      switches.close();
    }
    if (!switched.isCompleted && client.userID == account) return client;
  }
}

class StartingGroupsNotifier extends Notifier<StartingGroups> {
  static final _random = Random.secure();

  @override
  StartingGroups build() => const StartingGroups();

  AskedGroup ask(Client client, {required bool isGroup}) {
    final group = (
      isGroup: isGroup,
      account: client.userID,
      before: {for (final room in roomsToShow(client)) room.id},
      request: [
        for (var i = 0; i < 8; i++)
          _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0'),
      ].join(),
      lost: null,
    );
    _set(asked: [...state.asked, group]);
    return group;
  }

  /// The homeserver made [roomId] for [group].
  void made(AskedGroup group, String roomId) =>
      _set(asked: _without(group), made: {...state.made, roomId});

  /// The homeserver made nothing for [group].
  void refused(AskedGroup group) => _set(asked: _without(group));

  /// The answer for [group] got lost: waits for the room it may have made, and
  /// comes back with that, however long this client is offline or another
  /// account is active. Null when Hardline closes before.
  Future<({String roomId, Client client})?> lost(
    Client client,
    AskedGroup group,
  ) async {
    _set(
      asked: [
        ..._without(group),
        (
          isGroup: group.isGroup,
          account: group.account,
          before: group.before,
          request: group.request,
          lost: DateTime.now(),
        ),
      ],
    );
    String? find(Client client) =>
        client.rooms.where((room) => _isFor(room, group)).firstOrNull?.id;
    var current = client;
    var roomId = find(client);
    while (roomId == null) {
      final synced = await syncedClient(ref.container, group.account);
      if (synced == null) return null;
      current = synced;
      roomId = find(synced);
    }
    if (!ref.mounted) return null;
    made(group, roomId);
    return (roomId: roomId, client: current);
  }

  void plain(String roomId) => _set(plain: {...state.plain, roomId});

  List<AskedGroup> _without(AskedGroup group) => [
    for (final other in state.asked)
      if (other.request != group.request) other,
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

/// The new rooms of [StartingGroups] not known to be encrypted yet, however long
/// sync takes to say so. Written in now, a message would go out in the clear.
final startingGroupRoomsProvider = Provider<Set<String>>((ref) {
  final groups = ref.watch(startingGroupsProvider);
  if (groups.asked.isEmpty && groups.made.isEmpty) return const {};
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  return {
    for (final roomId in groups.made)
      if (!groups.plain.contains(roomId) &&
          !(client.getRoomById(roomId)?.encrypted ?? false))
        roomId,
    if (groups.asked.isNotEmpty)
      for (final room in client.rooms)
        if (!room.encrypted &&
            groups.asked.any((group) => _mayBeFor(room, group)))
          room.id,
  };
});
