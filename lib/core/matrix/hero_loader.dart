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
/// room is therefore attempted once per session, and a group chat again when its
/// number of members changes: the loader is rebuilt when the signed-in user
/// changes (see [heroLoaderProvider]).
class HeroLoader {
  /// By room id: what it was last loaded for, see [_occasionOf].
  final Map<String, String> _attempted = {};

  void ensureLoaded(Iterable<Room> rooms) {
    for (final room in rooms) {
      final occasion = _occasionOf(room);
      if (_attempted[room.id] == occasion) continue;
      _attempted[room.id] = occasion;
      _load(room);
    }
  }

  /// A group chat is loaded again when its number of members changes: the SDK
  /// keeps who came and went out of memory until the room is opened. Loading
  /// changes neither number, so this does not loop.
  static String _occasionOf(Room room) {
    if (!isGroupChat(room)) return '';
    final summary = room.summary;
    return '${summary.mJoinedMemberCount} ${summary.mInvitedMemberCount}';
  }

  Future<void> _load(Room room) async {
    try {
      await room.loadHeroUsers();
      // A group chat's picture is made of its members.
      if (isGroupChat(room) && !groupHasHeroes(room)) {
        await room.requestParticipants(
          const [Membership.join, Membership.invite],
          true,
          true,
        );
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
