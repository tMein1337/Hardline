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

/// A change to a room's pins that has not come back with a sync yet.
class _Write {
  _Write(this.apply);

  /// What the change does to a list, so that it can be laid over whatever
  /// the room's list has become since, somebody else's changes included.
  final List<String> Function(List<String> pins) apply;

  /// The state event the server made of it, once it has answered.
  String? eventId;

  /// The room's pins event when the server answered: until the room has
  /// another one, the sync has not brought anything past this write.
  String? seenAt;

  /// Lets go of it if no sync ever shows [eventId].
  Timer? expiry;
}

/// This account's changes to the pins, by room, until a sync brings them.
///
/// The room keeps its old list until then. A change built on that list would
/// put back what an earlier one took away, so every change here is laid over
/// the room's list together with the ones still on their way, and everything
/// that shows the pins shows that. The writes go out one after another, so
/// the server applies them in the order they were made, each as a whole new
/// list built at the moment it is sent. A write counts as arrived once the
/// room's pins event is the one the server made of it (and every write
/// before it with it). When the room's pins event is instead one this account
/// did not send, newer than a write's answer, somebody changed the pins after
/// it: the answered writes are in the room's list by then (or overruled), and
/// laying them over again would undo that change. Any write that still never
/// shows is let go after a while.
class SentPins extends Notifier<Map<String, int>> {
  final _writes = <String, List<_Write>>{};
  final _queues = <String, Future<void>>{};

  /// The pins events this account made, by room, while it has writes: a
  /// sync showing one of them is not somebody else's change.
  final _own = <String, Set<String>>{};

  static const heldFor = Duration(seconds: 10);

  @override
  Map<String, int> build() {
    ref.onDispose(() {
      for (final writes in _writes.values) {
        for (final write in writes) {
          write.expiry?.cancel();
        }
      }
    });
    return const {};
  }

  /// The pins of [room] as they are about to be.
  List<String> current(Room room) => _laid(room, _pending(room));

  List<_Write> _pending(Room room) {
    final writes = _writes[room.id];
    if (writes == null || writes.isEmpty) return const [];
    final event = room.getState(EventTypes.RoomPinnedEvents);
    final arrived = event is Event
        ? writes.lastIndexWhere((write) => write.eventId == event.eventId)
        : -1;
    if (arrived >= 0) _settle(writes, writes.take(arrived + 1).toList());
    final stateId = event is Event ? event.eventId : null;
    final foreign =
        stateId != null && !(_own[room.id]?.contains(stateId) ?? false);
    if (foreign) {
      _settle(writes, [
        for (final write in writes)
          if (write.eventId != null && write.seenAt != stateId) write,
      ]);
    }
    if (writes.isEmpty) _own.remove(room.id);
    return writes;
  }

  static void _settle(List<_Write> writes, List<_Write> done) {
    for (final write in done) {
      write.expiry?.cancel();
      writes.remove(write);
    }
  }

  static List<String> _laid(Room room, Iterable<_Write> writes) {
    var pins = room.pinnedEventIds;
    for (final write in writes) {
      pins = write.apply(pins);
    }
    return pins;
  }

  /// Changes the pins of [room] by [apply], after whatever is still being
  /// sent. Throws what the server says; the change is then dropped.
  Future<void> change(
    Room room,
    List<String> Function(List<String> pins) apply,
  ) {
    final roomId = room.id;
    final write = _Write(apply);
    (_writes[roomId] ??= []).add(write);
    _changed(roomId);
    final sent = (_queues[roomId] ?? Future<void>.value()).then((_) async {
      final pending = _pending(room);
      final upTo = pending.indexOf(write);
      final next = _laid(room, pending.take(upTo + 1));
      try {
        write.eventId = await room.setPinnedEvents(next);
      } catch (_) {
        _writes[roomId]?.remove(write);
        _changed(roomId);
        rethrow;
      }
      final state = room.getState(EventTypes.RoomPinnedEvents);
      write.seenAt = state is Event ? state.eventId : null;
      (_own[roomId] ??= {}).add(write.eventId!);
      // The sync may have come with the answer.
      if (_pending(room).contains(write)) {
        write.expiry = Timer(heldFor, () {
          if (_writes[roomId]?.remove(write) ?? false) _changed(roomId);
        });
      }
      _changed(roomId);
    });
    // The next write waits for this one whether or not it went through.
    _queues[roomId] = sent.then((_) {}, onError: (_) {});
    return sent;
  }

  /// Pins [eventId] in [room], or unpins it. Sends nothing when the
  /// message is already the way it is asked to be.
  Future<void> setPinned(
    Room room,
    String eventId, {
    required bool pinned,
  }) async {
    final now = current(room);
    if (now.contains(eventId) == pinned) return;
    await change(
      room,
      (pins) => pinned ? withPin(pins, eventId) : withoutPin(pins, eventId),
    );
  }

  void _changed(String roomId) {
    if (!ref.mounted) return;
    state = {...state, roomId: (state[roomId] ?? 0) + 1};
  }
}

final sentPinsProvider = NotifierProvider<SentPins, Map<String, int>>(
  SentPins.new,
);
