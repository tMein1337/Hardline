// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../../core/matrix/room_capabilities.dart';
import '../../core/matrix/space_children.dart';
import '../../core/util/display_name.dart';
import 'room_members.dart';

/// The two ways of taking somebody out of a room.
enum Expulsion {
  /// They can come back if the room lets them.
  remove,

  /// They cannot, until the ban is lifted.
  ban;

  /// Whether this account may do it to [userId] in [room], going by power
  /// alone: whether they are in there is a separate question.
  bool allowedIn(Room room, String userId) =>
      room.membership == Membership.join &&
      userId != room.client.userID &&
      (this == ban ? room.canBan : room.canKick) &&
      outranks(room, userId);

  Future<void> run(
    Client client,
    String roomId,
    String userId, {
    String? reason,
  }) => this == ban
      ? client.ban(roomId, userId, reason: reason)
      : client.kick(roomId, userId, reason: reason);
}

/// What a space holds, itself included, with the spaces inside it.
///
/// [rooms] starts with the spaces, outermost first. [notJoined] are the ones
/// this account is not in and can therefore do nothing about.
@visibleForTesting
({List<Room> rooms, Set<String> notJoined}) contentsOf(Room space) {
  final spaces = <Room>[space];
  final rooms = <Room>[];
  final notJoined = <String>{};
  final seen = {space.id};
  // Spaces can contain each other, so each is visited once.
  for (var i = 0; i < spaces.length; i++) {
    for (final id in childRoomIdsOf(spaces[i])) {
      if (!seen.add(id)) continue;
      final child = space.client.getRoomById(id);
      if (child == null || child.membership != Membership.join) {
        notJoined.add(id);
      } else {
        (child.isSpace ? spaces : rooms).add(child);
      }
    }
  }
  return (rooms: [...spaces, ...rooms], notJoined: notJoined);
}

/// The space somebody in [room] can be taken out of as a whole, or null when
/// there is none this account has the power for.
///
/// [preferred], the space on screen, wins when the room is anywhere in it.
Room? spaceToExpelFrom(
  Room room,
  String userId,
  Expulsion expulsion, {
  String? preferred,
}) {
  if (room.isSpace || isPeopleChat(room)) return null;
  final client = room.client;
  bool allowed(Room space) =>
      space.isSpace && expulsion.allowedIn(space, userId);

  final shown = preferred == null ? null : client.getRoomById(preferred);
  if (shown != null &&
      allowed(shown) &&
      contentsOf(shown).rooms.contains(room)) {
    return shown;
  }
  return client.rooms
      .where(
        (space) => allowed(space) && childRoomIdsOf(space).contains(room.id),
      )
      .firstOrNull;
}

/// How taking somebody out of a whole space went.
@immutable
class SpaceExpulsion {
  const SpaceExpulsion({
    required this.changed,
    required this.leftOut,
    required this.notJoined,
    this.spaceError,
  });

  /// How many rooms they were taken out of, or banned from.
  final int changed;

  /// The names of the rooms where that was not possible.
  final List<String> leftOut;

  /// How many rooms of the space this account is not in.
  final int notJoined;

  /// Why it failed in the space itself, which is not in [leftOut] then. They
  /// can still get into its other rooms from there.
  final Object? spaceError;
}

/// Removes or bans [userId] in [space] and everything in it.
///
/// The spaces come first: a room open to a space's members would otherwise let
/// them straight back in. One room that fails does not stop the others.
Future<SpaceExpulsion> expelFromSpace(
  Room space,
  String userId,
  Expulsion expulsion, {
  String? reason,
}) async {
  final (:rooms, :notJoined) = contentsOf(space);
  final leftOut = <String>[];
  var changed = 0;
  Object? spaceError;

  for (final room in rooms) {
    if (room.isDirectChat) continue;
    try {
      await room.postLoad();
      final due = switch (expulsion) {
        // A ban keeps out somebody who has never been in there, too, and a
        // second one does no harm: no need to ask the server first.
        Expulsion.ban => _loaded(room, userId) != Membership.ban,
        Expulsion.remove => const {
          Membership.join,
          Membership.invite,
          Membership.knock,
        }.contains(_loaded(room, userId) ?? await _onServer(room, userId)),
      };
      if (!due) continue;
      if (expulsion.allowedIn(room, userId)) {
        await waitingOutLimits(
          () => expulsion.run(space.client, room.id, userId, reason: reason),
        );
        changed++;
        continue;
      }
    } catch (error, trace) {
      Logs().w('[Hardline] ${expulsion.name} in a space failed', error, trace);
      if (room == space) {
        spaceError = error;
        continue;
      }
    }
    leftOut.add(displaySafeName(room.getLocalizedDisplayname()));
  }
  return SpaceExpulsion(
    changed: changed,
    leftOut: leftOut,
    notJoined: notJoined.length,
    spaceError: spaceError,
  );
}

/// How [userId] stands in [room], as far as this client has loaded it.
Membership? _loaded(Room room, String userId) =>
    room.getState(EventTypes.RoomMember, userId)?.asUser(room).membership;

/// How [userId] stands in [room] according to the server. Null for somebody
/// who was never there.
///
/// Not through [Room.requestUser], which answers null for a failed request
/// too: they would pass for gone and stay in the room unnoticed.
Future<Membership?> _onServer(Room room, String userId) async {
  try {
    final content = await waitingOutLimits(
      () => room.client.getRoomStateWithKey(
        room.id,
        EventTypes.RoomMember,
        userId,
      ),
    );
    return Membership.values.asNameMap()[content['membership']];
  } on MatrixException catch (error) {
    if (error.error == MatrixError.M_NOT_FOUND) return null;
    rethrow;
  }
}

/// One member of [room], from the store or the server where lazy loading has
/// left them out.
Future<User?> loadMember(Room room, String userId) async {
  // Until this, sync's changes to members are not kept.
  await room.postLoad();
  return room.requestUser(userId, requestProfile: false);
}
