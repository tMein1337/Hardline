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

  /// When a question that failed may be asked again.
  final _retryAt = <(String, String, String), DateTime>{};
  bool _running = false;

  Future<void> check() async {
    if (_running) return;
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
          final retryAt = _retryAt[key];
          if (retryAt != null && DateTime.now().isBefore(retryAt)) continue;
          // One after another, so a busy room does not send a burst.
          try {
            await _ask(room, userId);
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

/// Brings up to date who of [room]'s call is in the room, before a join.
///
/// The SDK does not put member events into the memory of a room that has not
/// been loaded yet, and loading it leaves them out. Somebody banned meanwhile
/// would still count as in the call, and be sent the media key.
///
/// The server is asked about everybody known as gone, for at most [patience].
/// Returns whom it did not answer for: they are sent no key, but may well be in
/// the call, which a join has to reckon with; see [callersFor].
Future<Set<String>> refreshCallMembers(
  Room room, {
  Duration patience = const Duration(seconds: 3),
}) async {
  final userIds = {
    for (final call in unexpiredMembershipsOf(room)) call.userId,
  };
  final answered = await Future.wait([
    for (final userId in userIds) _refresh(room, userId, patience),
  ]);
  return {
    for (final (index, userId) in userIds.indexed)
      if (!answered[index]) userId,
  };
}

/// Who a join of [room]'s call has to reckon with, given the people whose
/// being there is [unknown].
///
/// Those count only while nobody is known to be in the call: leaving them out
/// then could start a second call on another server, and ring everybody for it.
/// Never somebody last known as banned, whose choice of server is not to be
/// trusted.
List<MatrixRtcMembership> callersFor(Room room, Set<String> unknown) {
  final known = liveMembershipsOf(room);
  if (known.isNotEmpty) return known;
  bool banned(String userId) =>
      room.getState(EventTypes.RoomMember, userId)?.content['membership'] ==
      'ban';
  return [
    for (final call in unexpiredMembershipsOf(room))
      if (unknown.contains(call.userId) && !banned(call.userId)) call,
  ];
}

/// Whether it is known now if [userId] is in [room].
Future<bool> _refresh(Room room, String userId, Duration patience) async {
  if (isInRoom(room, userId)) {
    final stored = await room.client.database.getUser(userId, room);
    if (stored == null || stored.membership == Membership.join) return true;
    room.setState(stored);
  }
  try {
    await _ask(room, userId).timeout(patience);
    return true;
  } catch (error) {
    debugPrint('[voice] asking about a member failed: $error');
    return false;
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
