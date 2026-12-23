// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import 'matrix_rtc_membership.dart';

/// Asks the server about people who hold a call membership in a room they are
/// not in, as far as this client knows.
///
/// [liveMembershipsOf] leaves them out. Usually rightly, but members are loaded
/// lazily, so somebody's return can be missing from a sync with a gap, and they
/// would stay hidden for as long as nothing else mentions them. Comparing the
/// times of the two events would not do: each comes from its sender's server,
/// and a clock set ahead would keep somebody banned in the call, media key
/// included.
///
/// Once per call membership and departure; a question that failed is asked again
/// after [retryAfter].
class DepartedMemberCheck {
  DepartedMemberCheck(
    this._client, {
    this.retryAfter = const Duration(minutes: 1),
    this.patience = const Duration(seconds: 30),
  });

  final Client _client;
  final Duration retryAfter;

  /// How long one question may take, before it counts as failed.
  final Duration patience;

  /// Per room and person, what was known when the server was asked.
  final _asked = <(String, String), (StrippedStateEvent?, DateTime)>{};

  /// When a question that failed may be asked again.
  final _retryAt = <(String, String), DateTime>{};
  bool _running = false;

  Future<void> check() async {
    if (_running) return;
    _running = true;
    try {
      for (final room in _client.rooms.toList()) {
        if (room.membership != Membership.join) continue;
        // By person: how many memberships one has is up to them.
        final newest = <String, DateTime>{};
        for (final call in unexpiredMembershipsOf(room)) {
          final other = newest[call.userId];
          if (other == null || call.createdTs.isAfter(other)) {
            newest[call.userId] = call.createdTs;
          }
        }
        for (final MapEntry(key: userId, value: createdTs) in newest.entries) {
          if (isInRoom(room, userId)) continue;
          final key = (room.id, userId);
          final known = (
            room.getState(EventTypes.RoomMember, userId),
            createdTs,
          );
          if (_asked[key] == known) continue;
          final retryAt = _retryAt[key];
          if (retryAt != null && DateTime.now().isBefore(retryAt)) continue;
          // One after another, so a busy room does not send a burst.
          try {
            // Member events only reach the memory of a room that is loaded.
            await room.postLoad();
            await _ask(room, userId).timeout(patience);
            _asked[key] = known;
            _retryAt.remove(key);
          } catch (error) {
            _retryAt[key] = DateTime.now().add(retryAfter);
            debugPrint('[voice] asking about a member failed: $error');
          }
        }
      }
    } finally {
      _running = false;
    }
  }
}

/// Asks the server which of the people in [room]'s call are in the room.
///
/// For a join, which sends them the media key, goes by the call server they
/// name and hands it a token. What this client knows is not enough for that:
/// members are loaded lazily, and the SDK keeps member events out of the memory
/// of a room that has not been loaded yet.
///
/// A few at a time, and again after an error, so a server that limits requests
/// gets through. For whoever it has not answered by [patience], what is stored
/// decides, and somebody not known at all counts as gone. Throws if that leaves
/// nobody else in the call: going ahead could start a second one beside it.
Future<void> refreshCallMembers(
  Room room, {
  Duration patience = const Duration(seconds: 10),
  Duration pause = const Duration(seconds: 1),
}) async {
  final own = room.client.userID;
  final open = {for (final call in unexpiredMembershipsOf(room)) call.userId}
    ..remove(own);
  final waiting = open.toList();
  final deadline = DateTime.now().add(patience);
  bool late() => !DateTime.now().isBefore(deadline);

  Future<void> work() async {
    while (waiting.isNotEmpty) {
      final userId = waiting.removeLast();
      while (!late()) {
        try {
          // One that hangs is given up early enough for another try.
          await _ask(room, userId).timeout(patience ~/ 3);
          open.remove(userId);
          break;
        } catch (error) {
          debugPrint('[voice] asking about a member failed: $error');
          if (_isForbidden(error)) rethrow;
          await Future<void>.delayed(pause);
        }
      }
    }
  }

  await Future.wait([for (var i = 0; i < 6; i++) work()]);
  if (open.isEmpty) return;

  // Said to be the homeserver's doing by `describeJoinFailure`.
  Never fail() => throw http.ClientException('no answer about a member');
  await Future.wait([
    for (final userId in open) _readStored(room, userId),
  ]).timeout(patience ~/ 3, onTimeout: fail);
  // One of this very device is left over from an earlier call.
  final others = liveMembershipsOf(room).where(
    (call) => call.userId != own || call.deviceId != room.client.deviceID,
  );
  if (others.isEmpty) fail();
}

/// Whether [error] says that this account may not ask, which tells nothing
/// about the person asked about.
bool _isForbidden(Object error) =>
    error is MatrixException && error.error == MatrixError.M_FORBIDDEN;

/// Goes by the database for [userId], whom the server did not answer for.
///
/// Memory can lack a departure that the database has; see [refreshCallMembers].
/// Not the other way round: a departure in memory stands until the server says
/// otherwise. So does not being known at all, which counts as one from here on:
/// [DepartedMemberCheck] asks again, and puts it right.
Future<void> _readStored(Room room, String userId) async {
  final known = room.getState(EventTypes.RoomMember, userId);
  if (!isInRoom(room, userId)) return;
  final database = room.client.database;
  // In a transaction, because a sync updates memory first and the database
  // after, and the one it is replacing must not come back.
  await database.transaction(() async {
    final stored = await database.getUser(userId, room);
    // News that came while this waited its turn stand.
    if (!identical(room.getState(EventTypes.RoomMember, userId), known)) return;
    if (known != null &&
        (stored == null || stored.membership == Membership.join))
      return;
    room.setState(stored ?? User(userId, room: room, membership: 'leave'));
  });
}

/// Asks the server whether [userId] is in [room], and takes over the answer.
///
/// Throws if something else changed what is known meanwhile. That may be a sync
/// with newer news, but also the SDK reading its database or making up a
/// member it could not get, so it has to be asked again.
Future<void> _ask(Room room, String userId) async {
  final client = room.client;
  final known = room.getState(EventTypes.RoomMember, userId);
  Map<String, Object?> content;
  try {
    content = await client.getRoomStateWithKey(
      room.id,
      EventTypes.RoomMember,
      userId,
    );
  } on MatrixException catch (error) {
    if (error.error != MatrixError.M_NOT_FOUND) rethrow;
    content = const {'membership': 'leave'};
  }
  bool holds(StrippedStateEvent? state) =>
      identical(room.getState(EventTypes.RoomMember, userId), state);
  final membership = content.tryGet<String>('membership') ?? 'leave';
  final current = room.getState(EventTypes.RoomMember, userId);
  if (current?.content['membership'] == membership) return;
  if (!holds(known)) throw StateError('the member changed meanwhile');
  final user = User(
    userId,
    room: room,
    membership: membership,
    displayName: content.tryGet<String>('displayname', TryGet.silent),
    avatarUrl: content.tryGet<String>('avatar_url', TryGet.silent),
  );
  // Announces itself, so the call and the lists pick it up.
  room.setState(user);
  // Not waited for: during a large sync the database is busy for long.
  unawaited(
    client.database
        .transaction(() async {
          // A sync may have brought a ban while this waited its turn.
          if (!holds(user)) return;
          await client.database.storeEventUpdate(
            room.id,
            user,
            EventUpdateType.state,
            client,
          );
        })
        .catchError((Object error) {
          debugPrint('[voice] storing a member failed: $error');
        }),
  );
}

final _departedMemberCheckProvider = Provider<DepartedMemberCheck>(
  (ref) => DepartedMemberCheck(ref.watch(clientProvider)),
);

/// Drives the check off the sync tick, like `staleMembershipSweepProvider`.
final departedMemberCheckProvider = Provider<void>((ref) {
  ref.watch(matrixTickProvider);
  unawaited(ref.read(_departedMemberCheckProvider).check());
});
