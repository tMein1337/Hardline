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
  });

  final Client _client;
  final Duration retryAfter;

  /// Per room, person and device, what was known when the server was asked.
  final _asked = <(String, String, String), (StrippedStateEvent?, DateTime)>{};
  DateTime _notBefore = DateTime.fromMillisecondsSinceEpoch(0);
  bool _running = false;

  Future<void> check() async {
    if (_running || DateTime.now().isBefore(_notBefore)) return;
    _running = true;
    try {
      for (final room in _client.rooms.toList()) {
        if (room.membership != Membership.join) continue;
        for (final call in unexpiredMembershipsOf(room)) {
          final userId = call.userId;
          if (isInRoom(room, userId)) continue;
          final key = (room.id, userId, call.deviceId);
          final known = (
            room.getState(EventTypes.RoomMember, userId),
            call.createdTs,
          );
          if (_asked[key] == known) continue;
          // One after another, so a busy room does not send a burst.
          await _ask(room, userId);
          _asked[key] = known;
        }
      }
    } catch (error) {
      _notBefore = DateTime.now().add(retryAfter);
      debugPrint('[voice] asking about a member failed: $error');
    } finally {
      _running = false;
    }
  }
}

/// Asks the server whether [userId] is in [room], and takes over a yes.
Future<void> _ask(Room room, String userId) async {
  final client = room.client;
  // Member events only reach the memory of a room that is loaded.
  await room.postLoad();
  final known = room.getState(EventTypes.RoomMember, userId);
  final Map<String, Object?> content;
  try {
    content = await client.getRoomStateWithKey(
      room.id,
      EventTypes.RoomMember,
      userId,
    );
  } on MatrixException catch (error) {
    const refusals = {MatrixError.M_FORBIDDEN, MatrixError.M_NOT_FOUND};
    if (refusals.contains(error.error)) return;
    rethrow;
  }
  bool holds(StrippedStateEvent? state) =>
      identical(room.getState(EventTypes.RoomMember, userId), state);
  // A sync that was faster is as recent as this answer or more so.
  if (content['membership'] != 'join' || !holds(known)) return;
  final user = User(
    userId,
    room: room,
    membership: 'join',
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

/// Takes over departures of people in [room]'s call that only the database has.
///
/// The SDK does not put member events into the memory of a room that has not
/// been loaded yet, and loading it leaves them out. Somebody banned meanwhile
/// would still count as in the call, and be sent the media key.
///
/// The server is asked about each, for at most [patience]: a join goes by who
/// is in the call to choose its server and to decide whether to ring.
Future<void> refreshCallMembers(
  Room room, {
  Duration patience = const Duration(seconds: 3),
}) async {
  final userIds = {for (final call in liveMembershipsOf(room)) call.userId};
  await Future.wait([
    for (final userId in userIds) _refresh(room, userId, patience),
  ]);
}

Future<void> _refresh(Room room, String userId, Duration patience) async {
  final stored = await room.client.database.getUser(userId, room);
  if (stored == null || stored.membership == Membership.join) return;
  room.setState(stored);
  try {
    await _ask(room, userId).timeout(patience);
  } catch (error) {
    debugPrint('[voice] asking about a member failed: $error');
  }
}

final _departedMemberCheckProvider = Provider<DepartedMemberCheck>(
  (ref) => DepartedMemberCheck(ref.watch(clientProvider)),
);

/// Drives the check off the sync tick, like `staleMembershipSweepProvider`.
final departedMemberCheckProvider = Provider<void>((ref) {
  ref.watch(matrixTickProvider);
  unawaited(ref.read(_departedMemberCheckProvider).check());
});
