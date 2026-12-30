// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/login_state_provider.dart';
import '../../spaces/space_summary.dart';
import 'pinned_dms.dart';

/// The order somebody dragged their spaces into, "Other rooms" among them,
/// with the chats of [dockedChatsProvider] between them.
///
/// Empty until the first drag: until then the spaces stay in the order they
/// come in. Spaces pinned to the dock keep their place here, for when they
/// are unpinned.
class SpaceOrderController extends Notifier<List<String>> {
  static String keyFor(String userId) => 'space_order_v1:$userId';

  @override
  List<String> build() {
    // See `VoicePrefsController`: the client never changes, the login does.
    ref.watch(loginStateProvider);
    final userId = ref.watch(clientProvider).userID;
    if (userId == null) return const [];
    return ref.watch(prefsProvider).getStringList(keyFor(userId)) ?? const [];
  }

  /// Moves [id] in front of [before], or to the end without one. [shown] is
  /// every space there is and every chat among them, in the order they are in
  /// now.
  Future<void> placeBefore(
    String id,
    String? before, {
    required List<String> shown,
  }) async {
    final userId = ref.read(clientProvider).userID;
    if (userId == null) return;
    // A space that was left keeps its place: it may be joined again. "Other
    // rooms" is first until it is moved, also while there are none.
    final now = [
      ...{
        if (!state.contains(kOtherRoomsId)) kOtherRoomsId,
        ...state,
        ...shown,
      },
    ];
    final next = movedBefore(now, id, before);
    // Put back where it was picked up: nobody has chosen an order yet.
    if (state.isEmpty && listEquals(next, now)) return;
    await _save(userId, next);
  }

  /// Forgets the place of [id].
  Future<void> remove(String id) async {
    final userId = ref.read(clientProvider).userID;
    if (userId == null || !state.contains(id)) return;
    await _save(userId, [
      for (final other in state)
        if (other != id) other,
    ]);
  }

  Future<void> _save(String userId, List<String> next) async {
    state = next;
    await ref.read(prefsProvider).setStringList(keyFor(userId), next);
  }
}

final spaceOrderProvider = NotifierProvider<SpaceOrderController, List<String>>(
  SpaceOrderController.new,
);

/// The chats somebody put among the spaces of the dock, below its pin zone.
/// Where among them each stands is in [spaceOrderProvider].
///
/// Kept apart from that order because it is synced as a whole: chats put into
/// the dock on two computers at once must both stay.
class DockedChatsController extends Notifier<List<String>> {
  static String keyFor(String userId) => 'dock_chats_v1:$userId';

  @override
  List<String> build() {
    // See `VoicePrefsController`: the client never changes, the login does.
    ref.watch(loginStateProvider);
    final userId = ref.watch(clientProvider).userID;
    if (userId == null) return const [];
    return ref.watch(prefsProvider).getStringList(keyFor(userId)) ?? const [];
  }

  Future<void> add(String id) async {
    if (!state.contains(id)) await _save([...state, id]);
  }

  Future<void> remove(String id) async {
    if (!state.contains(id)) return;
    await Future.wait([
      _save([
        for (final other in state)
          if (other != id) other,
      ]),
      ref.read(spaceOrderProvider.notifier).remove(id),
    ]);
  }

  Future<void> _save(List<String> next) async {
    final userId = ref.read(clientProvider).userID;
    if (userId == null) return;
    state = next;
    await ref.read(prefsProvider).setStringList(keyFor(userId), next);
  }
}

final dockedChatsProvider =
    NotifierProvider<DockedChatsController, List<String>>(
      DockedChatsController.new,
    );

/// [items] in the order of [saved]; what that does not name goes to the end,
/// in the order it came.
List<T> arranged<T>(
  List<T> items,
  List<String> saved,
  String Function(T) idOf,
) {
  final byId = {for (final item in items) idOf(item): item};
  return [for (final id in saved) ?byId.remove(id), ...byId.values];
}
