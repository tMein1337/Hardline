// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/login_state_provider.dart';

/// The two places a direct chat can be pinned to. They are independent: one
/// person can be pinned in both. A space can only be pinned to the dock.
enum PinZone {
  /// The spaces dock, below Home, above the spaces: one click away from
  /// anywhere. Holds the ids of chats and of spaces, in one order.
  dock('pinned_dms_v1'),

  /// The top of Home's room card, above all other direct chats.
  top('pinned_dms_top_v1');

  const PinZone(this.prefix);

  /// Per account: which direct chats one person pinned is nobody else's
  /// business on a shared computer.
  final String prefix;

  String keyFor(String userId) => '$prefix:$userId';
}

/// What is pinned to one [PinZone], in the order it sits there.
abstract class PinnedDmsBase extends Notifier<List<String>> {
  PinZone get zone;

  @override
  List<String> build() {
    // See `VoicePrefsController`: the client never changes, the login does.
    ref.watch(loginStateProvider);
    final userId = ref.watch(clientProvider).userID;
    if (userId == null) return const [];
    return ref.watch(prefsProvider).getStringList(zone.keyFor(userId)) ??
        const [];
  }

  bool isPinned(String roomId) => state.contains(roomId);

  /// Pins [roomId] at [index], or moves it there when it is pinned already.
  Future<void> place(String roomId, int index) {
    final rest = [
      for (final id in state)
        if (id != roomId) id,
    ];
    rest.insert(index.clamp(0, rest.length), roomId);
    return _save(rest);
  }

  /// Pins [roomId] in front of [before], or at the end without one.
  ///
  /// The list may hold rooms that are gone and not shown, so a place on
  /// screen is named by what follows it rather than counted.
  Future<void> placeBefore(String roomId, String? before) =>
      _save(movedBefore(state, roomId, before));

  Future<void> unpin(String roomId) => _save([
    for (final id in state)
      if (id != roomId) id,
  ]);

  Future<void> toggle(String roomId) =>
      isPinned(roomId) ? unpin(roomId) : place(roomId, state.length);

  Future<void> _save(List<String> next) async {
    final userId = ref.read(clientProvider).userID;
    if (userId == null) return;
    state = next;
    await ref.read(prefsProvider).setStringList(zone.keyFor(userId), next);
  }
}

/// [ids] with [id] moved in front of [before], or to the end without one.
List<String> movedBefore(List<String> ids, String id, String? before) {
  final rest = [
    for (final other in ids)
      if (other != id) other,
  ];
  final at = before == null ? -1 : rest.indexOf(before);
  return rest..insert(at < 0 ? rest.length : at, id);
}

/// Direct chats and spaces pinned to the spaces dock.
///
/// Direct chats live under Home; a pinned one also gets an entry of its own
/// in the dock, so the people you talk to most are one click away from
/// anywhere.
class PinnedDmsController extends PinnedDmsBase {
  @override
  PinZone get zone => PinZone.dock;
}

/// Direct chats pinned to the top of Home, above all the others.
class PinnedTopDmsController extends PinnedDmsBase {
  @override
  PinZone get zone => PinZone.top;
}

final pinnedDmsProvider = NotifierProvider<PinnedDmsController, List<String>>(
  PinnedDmsController.new,
);

final pinnedTopDmsProvider =
    NotifierProvider<PinnedTopDmsController, List<String>>(
      PinnedTopDmsController.new,
    );

/// The provider holding [zone]'s pins.
NotifierProvider<PinnedDmsBase, List<String>> pinsOf(PinZone zone) =>
    switch (zone) {
      PinZone.dock => pinnedDmsProvider,
      PinZone.top => pinnedTopDmsProvider,
    };
