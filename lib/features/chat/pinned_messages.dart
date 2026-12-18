// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/room_capabilities.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';

/// The messages pinned in a room, and whether this account may change them.
///
/// A room's pins are one state event, `m.room.pinned_events`, holding a list of
/// event ids. Every member sees the same list; pinning is changing that event.
@immutable
class PinnedMessages {
  const PinnedMessages({required this.ids, required this.canEdit});

  static const none = PinnedMessages(ids: [], canEdit: false);

  /// As the event lists them. Clients append new pins, so the last is the
  /// newest.
  final List<String> ids;

  /// Whether this account may pin and unpin.
  final bool canEdit;

  bool get isEmpty => ids.isEmpty;

  bool contains(String eventId) => ids.contains(eventId);

  /// Newest pin first: the order the banner and the list show them in, since
  /// what was pinned last is most likely what people are meant to see now.
  List<String> get newestFirst => ids.reversed.toList(growable: false);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PinnedMessages &&
          canEdit == other.canEdit &&
          listEquals(ids, other.ids);

  @override
  int get hashCode => Object.hash(canEdit, Object.hashAll(ids));
}

/// The pins of the room with this id.
///
/// Compared by value, so a sync that leaves the pins alone rebuilds nothing.
final pinnedMessagesProvider = Provider.family<PinnedMessages, String>((
  ref,
  roomId,
) {
  ref.watch(matrixTickProvider);
  ref.watch(sentPinsProvider.select((sent) => sent[roomId]));
  final room = ref.watch(clientProvider).getRoomById(roomId);
  if (room == null) return PinnedMessages.none;
  return PinnedMessages(
    ids: List.unmodifiable(ref.read(sentPinsProvider.notifier).current(room)),
    canEdit: canPinMessages(room),
  );
});

/// [ids] with [eventId] pinned: added at the end, the newest place.
List<String> withPin(List<String> ids, String eventId) =>
    ids.contains(eventId) ? ids : [...ids, eventId];

/// [ids] without [eventId].
List<String> withoutPin(List<String> ids, String eventId) => [
  for (final id in ids)
    if (id != eventId) id,
];

/// The pins this account has sent, by room, until the room's own list
/// matches them.
///
/// The room keeps its old list until a sync brings the change. A second
/// change built on that list would put back what the first took away, so
/// every change here builds on what was sent last, and everything that shows
/// the pins shows that. Syncs in between (an earlier send's, somebody
/// else's) leave it standing: the last list sent is what the server ends up
/// with. If no sync ever confirms it, the room's list wins after a while.
class SentPins extends Notifier<Map<String, List<String>>> {
  final _expiry = <String, Timer>{};

  static const heldFor = Duration(seconds: 10);

  @override
  Map<String, List<String>> build() {
    ref.onDispose(() {
      for (final timer in _expiry.values) {
        timer.cancel();
      }
    });
    return const {};
  }

  /// The pins of [room] as they are about to be.
  List<String> current(Room room) {
    final sent = state[room.id];
    if (sent == null) return room.pinnedEventIds;
    if (!listEquals(sent, room.pinnedEventIds)) return sent;
    // Confirmed: from here on the room's list is the one to follow. Not
    // while whoever asked may be building.
    scheduleMicrotask(() => _drop(room.id, sent));
    return room.pinnedEventIds;
  }

  /// Sends [next] as the pins of [room]. Throws what the server says.
  Future<void> send(Room room, List<String> next) async {
    final roomId = room.id;
    final earlier = state[roomId];
    _expiry.remove(roomId)?.cancel();
    state = {...state, roomId: next};
    try {
      await room.setPinnedEvents(next);
      _expire(roomId, next);
    } catch (_) {
      if (identical(state[roomId], next)) {
        if (earlier == null) {
          _drop(roomId, next);
        } else {
          state = {...state, roomId: earlier};
          _expire(roomId, earlier);
        }
      }
      rethrow;
    }
  }

  /// Pins [eventId] in [room], or unpins it. Sends nothing when the
  /// message is already the way it is asked to be.
  Future<void> setPinned(
    Room room,
    String eventId, {
    required bool pinned,
  }) async {
    final now = current(room);
    final next = pinned ? withPin(now, eventId) : withoutPin(now, eventId);
    if (listEquals(next, now)) return;
    await send(room, next);
  }

  void _expire(String roomId, List<String> sent) {
    if (!identical(state[roomId], sent)) return;
    _expiry.remove(roomId)?.cancel();
    _expiry[roomId] = Timer(heldFor, () => _drop(roomId, sent));
  }

  void _drop(String roomId, List<String> sent) {
    if (!identical(state[roomId], sent)) return;
    _expiry.remove(roomId)?.cancel();
    state = {...state}..remove(roomId);
  }
}

final sentPinsProvider = NotifierProvider<SentPins, Map<String, List<String>>>(
  SentPins.new,
);
