// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../providers/injected_providers.dart';
import '../providers/own_profile_provider.dart';
import 'group_chats.dart';

/// Loads "hero" members so direct chats can show a real name.
///
/// A DM usually has no `m.room.name`; the SDK falls back to the other
/// participants, but only once they have been loaded. `loadHeroUsers()` fetches
/// them.
///
/// `_attempted` is load-bearing, not an optimisation. Loading heroes mutates
/// the store, which produces a tick, which recomputes the room list, which
/// would call this again — an unbounded loop burning CPU forever. Each room is
/// therefore attempted once per session; the loader is rebuilt when the
/// signed-in user changes (see [heroLoaderProvider]).
///
/// A group chat needs all its members, for its faces, and is loaded again when
/// a sync brings a change to them: the SDK keeps those out of memory until the
/// room is opened. Loading is no sync, so this does not loop either.
class HeroLoader {
  HeroLoader(Client client, {this.retryAfter = const Duration(seconds: 30)}) {
    _syncs = client.onSync.stream.listen(_noteChanges);
  }

  /// How long a group chat that could not be loaded is left alone.
  final Duration retryAfter;

  late final StreamSubscription<SyncUpdate> _syncs;

  /// By room id: what it was last loaded for, see [_occasionOf].
  final Map<String, String> _attempted = {};

  /// By room id: when to try a group chat again that could not be loaded.
  final Map<String, DateTime> _retryAt = {};

  /// By room id: loads under way. One at a time for each room, or an older
  /// answer could overwrite a newer one. What changes meanwhile is loaded with
  /// the tick that the first one's answer brings.
  final Set<String> _loading = {};

  void dispose() => unawaited(_syncs.cancel());

  void ensureLoaded(Iterable<Room> rooms) {
    for (final room in rooms) {
      if (_loading.contains(room.id)) continue;
      final occasion = _occasionOf(room);
      final due = _retryAt[room.id]?.isBefore(DateTime.now()) ?? false;
      if (_attempted[room.id] == occasion && !due) continue;
      _retryAt.remove(room.id);
      _attempted[room.id] = occasion;
      _load(room);
    }
  }

  /// The number of members as well as the events: a sync after a gap can bring
  /// the one without the other.
  static String _occasionOf(Room room) {
    if (!isGroupChat(room)) return '';
    final summary = room.summary;
    return '${summary.mJoinedMemberCount} ${summary.mInvitedMemberCount}';
  }

  void _noteChanges(SyncUpdate sync) {
    // A page of history, which the SDK hands out the same way.
    if (sync.nextBatch.isEmpty) return;
    for (final MapEntry(key: roomId, value: room)
        in (sync.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      // Another room has no occasion but the first.
      if ((_attempted[roomId] ?? '').isEmpty) continue;
      final timeline = room.timeline;
      if (timeline == null) continue;
      // After a gap the members who changed may be missing. Those outside the
      // timeline only say who wrote what is in it.
      if ((timeline.limited ?? false) ||
          (timeline.events ?? const []).any(
            (event) => event.type == EventTypes.RoomMember,
          )) {
        _attempted.remove(roomId);
      }
    }
  }

  Future<void> _load(Room room) async {
    _loading.add(room.id);
    try {
      await room.loadHeroUsers();
      if (isGroupChat(room)) {
        await room.requestParticipants(
          const [Membership.join, Membership.invite],
          true,
          true,
          // Matching numbers do not mean the same people: a sync after a gap
          // leaves out who came and went.
          true,
        );
      }
    } catch (error) {
      // Not worth surfacing: the room simply keeps its fallback name.
      debugPrint('Could not load heroes for ${room.id}: $error');
      if (isGroupChat(room)) {
        _retryAt[room.id] = DateTime.now().add(retryAfter);
      }
    } finally {
      _loading.remove(room.id);
    }
  }
}

/// A fresh loader for each signed-in user — after an account switch or a
/// sign-in on the same `Client`, the rooms (even ones with a known id) come
/// from a new session whose heroes have not been loaded.
final heroLoaderProvider = Provider<HeroLoader>((ref) {
  ref.watch(ownUserIdProvider);
  final loader = HeroLoader(ref.watch(clientProvider));
  ref.onDispose(loader.dispose);
  return loader;
});
