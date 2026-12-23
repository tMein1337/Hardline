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
/// Once per call membership: the answer stands until something new arrives.
class DepartedMemberCheck {
  DepartedMemberCheck(this._client);

  final Client _client;
  final _asked = <String>{};

  void check() {
    for (final room in _client.rooms) {
      if (room.membership != Membership.join) continue;
      final calls = room.states[kCallMemberEventType]?.values ?? const [];
      for (final call in calls.toList()) {
        if (call.content.isEmpty || isInRoom(room, call.senderId)) continue;
        final id = call is Event ? call.eventId : call.stateKey;
        if (!_asked.add('${room.id}|${call.senderId}|$id')) continue;
        unawaited(_ask(room, call.senderId));
      }
    }
  }

  Future<void> _ask(Room room, String userId) async {
    final known = room.getState(EventTypes.RoomMember, userId);
    try {
      final content = await _client.getRoomStateWithKey(
        room.id,
        EventTypes.RoomMember,
        userId,
      );
      if (content['membership'] != 'join') return;
      // A sync was faster, and is as recent as this answer or more so.
      if (!identical(room.getState(EventTypes.RoomMember, userId), known)) {
        return;
      }
      final user = User(
        userId,
        room: room,
        membership: 'join',
        displayName: content.tryGet<String>('displayname', TryGet.silent),
        avatarUrl: content.tryGet<String>('avatar_url', TryGet.silent),
      );
      // Announces itself, so the call and the lists pick it up.
      room.setState(user);
      await _client.database.transaction(
        () => _client.database.storeEventUpdate(
          room.id,
          user,
          EventUpdateType.state,
          _client,
        ),
      );
    } catch (error) {
      debugPrint('[voice] asking about a member of ${room.id} failed: $error');
    }
  }
}

final _departedMemberCheckProvider = Provider<DepartedMemberCheck>(
  (ref) => DepartedMemberCheck(ref.watch(clientProvider)),
);

/// Drives the check off the sync tick, like `staleMembershipSweepProvider`.
final departedMemberCheckProvider = Provider<void>((ref) {
  ref.watch(matrixTickProvider);
  ref.read(_departedMemberCheckProvider).check();
});
