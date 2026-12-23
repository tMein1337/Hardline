// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
            await _verify(room, userId).timeout(patience);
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

/// Brings up to date who of [room]'s call is in the room, before a join.
///
/// The SDK does not put member events into the memory of a room that has not
/// been loaded yet, and loading it leaves them out. Somebody banned meanwhile
/// would still count as in the call, be sent the media key, and have a say in
/// the call server, which is handed a token.
///
/// Throws when it stays open whether somebody is in the call: joining without
/// them could start a second call on another server. Somebody last known as
/// gone does not stop a join while others are there. In any case the server
/// has been silent for [patience] then, and a join needs it to answer.
Future<void> refreshCallMembers(
  Room room, {
  Duration patience = const Duration(seconds: 10),
}) async {
  final userIds = {
    for (final call in unexpiredMembershipsOf(room)) call.userId,
  };
  (Object, StackTrace)? open;
  await Future.wait([
    for (final userId in userIds)
      () async {
        var stored = true;
        try {
          await _readStored(room, userId).timeout(patience ~/ 4);
        } catch (error) {
          stored = false;
          debugPrint('[voice] reading a stored member failed: $error');
        }
        if (stored && isInRoom(room, userId)) return;
        try {
          await _ask(room, userId).timeout(patience);
        } catch (error, stack) {
          debugPrint('[voice] asking about a member failed: $error');
          if (!stored) rethrow;
          open = (error, stack);
        }
      }(),
  ]);
  if (open case (
    final error,
    final stack,
  ) when liveMembershipsOf(room).isEmpty) {
    Error.throwWithStackTrace(error, stack);
  }
}

/// Goes by the database first, and by the server if that says gone as well.
Future<void> _verify(Room room, String userId) async {
  await _readStored(room, userId);
  if (!isInRoom(room, userId)) await _ask(room, userId);
}

/// Takes what the database has on [userId] into the memory of [room].
///
/// Memory can be behind it, from the time before the room was loaded: an
/// invitation stays there although it has been accepted since. In a
/// transaction, because a sync updates memory first and the database after,
/// and the one it is replacing must not come back.
Future<void> _readStored(Room room, String userId) async {
  await room.postLoad();
  final database = room.client.database;
  await database.transaction(() async {
    final stored = await database.getUser(userId, room);
    if (stored == null) return;
    final known = room.getState(EventTypes.RoomMember, userId);
    if (known?.content['membership'] == stored.content['membership']) return;
    room.setState(stored);
  });
}

/// Asks the server whether [userId] is in [room], and takes over the answer.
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
    const refusals = {MatrixError.M_FORBIDDEN, MatrixError.M_NOT_FOUND};
    if (!refusals.contains(error.error)) rethrow;
    content = const {'membership': 'leave'};
  }
  bool holds(StrippedStateEvent? state) =>
      identical(room.getState(EventTypes.RoomMember, userId), state);
  // A sync that was faster is as recent as this answer or more so.
  if (!holds(known)) return;
  final membership = content.tryGet<String>('membership') ?? 'leave';
  if (known?.content['membership'] == membership) return;
  final user = User(
    userId,
    room: room,
    membership: membership,
    displayName: content.tryGet<String>('displayname', TryGet.silent),
    avatarUrl: content.tryGet<String>('avatar_url', TryGet.silent),
  );
  // Announces itself, so the call and the lists pick it up.
  room.setState(user);
  await client.database.transaction(() async {
    // A sync may have brought a ban while this waited its turn.
    if (!holds(user)) return;
    await client.database.storeEventUpdate(
      room.id,
      user,
      EventUpdateType.state,
      client,
    );
  });
}

final _departedMemberCheckProvider = Provider<DepartedMemberCheck>(
  (ref) => DepartedMemberCheck(ref.watch(clientProvider)),
);

/// Drives the check off the sync tick, like `staleMembershipSweepProvider`.
final departedMemberCheckProvider = Provider<void>((ref) {
  ref.watch(matrixTickProvider);
  unawaited(ref.read(_departedMemberCheckProvider).check());
});
