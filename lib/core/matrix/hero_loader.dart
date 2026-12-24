// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../providers/own_profile_provider.dart';
import 'group_chats.dart';

/// Loads "hero" members so direct chats can show a real name.
///
/// A DM usually has no `m.room.name`; the SDK falls back to the other
/// participants, but only once they have been loaded. `loadHeroUsers()` fetches
/// them.
///
/// The `_attempted` set is load-bearing, not an optimisation. Loading heroes
/// mutates the store, which produces a tick, which recomputes the room list,
/// which would call this again — an unbounded loop burning CPU forever. Each
/// room is therefore attempted exactly once per session: the loader is rebuilt
/// when the signed-in user changes (see [heroLoaderProvider]).
class HeroLoader {
  final Set<String> _attempted = {};

  void ensureLoaded(Iterable<Room> rooms) {
    for (final room in rooms) {
      // add() returns false if it was already present.
      if (_attempted.add(room.id)) _load(room);
    }
  }

  Future<void> _load(Room room) async {
    try {
      await room.loadHeroUsers();
      // The server names no heroes for a room with a name, and a group chat's
      // picture is made of its members.
      if (isGroupChat(room) && (room.summary.mHeroes ?? const []).isEmpty) {
        await room.requestParticipants(const [
          Membership.join,
          Membership.invite,
        ], true);
      }
    } catch (error) {
      // Not worth surfacing: the room simply keeps its fallback name.
      debugPrint('Could not load heroes for ${room.id}: $error');
    }
  }
}

/// A fresh loader for each signed-in user — after an account switch or a
/// sign-in on the same `Client`, the rooms (even ones with a known id) come
/// from a new session whose heroes have not been loaded.
final heroLoaderProvider = Provider<HeroLoader>((ref) {
  ref.watch(ownUserIdProvider);
  return HeroLoader();
});
