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

  /// How many syncs had come when the server answered. The one after that
  /// may have been asked for, and made, before the write was stored.
  int answeredAfterSyncs = 0;

  /// Lets go of it if no sync ever brings [eventId].
  Timer? expiry;
}

/// This account's changes to the pins, by room, until a sync brings them.
///
/// The room keeps its old list until then. A change built on that list would
/// put back what an earlier one took away, so every change here is laid over
/// the room's list together with the ones still on their way, and everything
/// that shows the pins shows that. The writes go out one after another, so
/// the server applies them in the order they were made, each as a whole new
/// list built at the moment it is sent.
///
/// A write has arrived when a sync brings the event the server made of it
/// (every write before it with it). Syncs come in the server's order, so
/// what somebody else changed before it is under it, and what they changed
/// after it is in the room's list by then: either way the room's list is
/// right from there on. A server asked for a state it already holds answers
/// with the event it has, which counts as arrived too. A limited sync leaves
/// out what came in between: one asked for after the answer that shows a
/// pins event of somebody else's but not ours means ours was older. Short of
/// those, a write is kept, even over syncs that lag behind the server's
/// answer, and only let go after a long while.
class SentPins extends Notifier<Map<String, int>> {
  final _writes = <String, List<_Write>>{};
  final _queues = <String, Future<void>>{};

  /// Pins events seen in syncs lately, by room: the sync can come before the
  /// server's answer to the request.
  final _seen = <String, List<String>>{};

  /// Server syncs heard so far. The client asks for each only once the last
  /// is in.
  int _syncs = 0;

  static const heldFor = Duration(minutes: 5);
  static const _seenKept = 50;

  @override
  Map<String, int> build() {
    final sub = ref.watch(clientProvider).onSync.stream.listen(_onSync);
    ref.onDispose(() {
      unawaited(sub.cancel());
      for (final writes in _writes.values) {
        for (final write in writes) {
          write.expiry?.cancel();
        }
      }
      // Another account, or none: nothing of this one's may linger.
      _writes.clear();
      _queues.clear();
      _seen.clear();
      _syncs = 0;
    });
    return const {};
  }

  /// The pins of [room] as they are about to be.
  List<String> current(Room room) {
    var pins = room.pinnedEventIds;
    for (final write in _writes[room.id] ?? const <_Write>[]) {
      pins = write.apply(pins);
    }
    return pins;
  }

  void _onSync(SyncUpdate sync) {
    // Only the server's: the SDK also passes on history pages, decrypted
    // events and send states as syncs of its own, with no batch token.
    final fromServer = sync.nextBatch.isNotEmpty;
    if (fromServer) _syncs++;
    final changed = <String>{};
    for (final MapEntry(key: roomId, value: update)
        in (sync.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      final writes = _writes[roomId];
      for (final event in [...?update.state, ...?update.timeline?.events]) {
        if (event.type != EventTypes.RoomPinnedEvents || event.stateKey != '') {
          continue;
        }
        final seen = _seen[roomId] ??= [];
        seen.add(event.eventId);
        if (seen.length > _seenKept) seen.removeAt(0);
        if (writes != null && _arrive(writes, event.eventId)) {
          changed.add(roomId);
        }
      }
    }
    // A limited sync, asked for after an answer, that shows somebody else's
    // pins event without ours: ours was in the gap it leaves out, older
    // than theirs.
    if (fromServer) {
      for (final MapEntry(key: roomId, value: update)
          in (sync.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
        final writes = _writes[roomId];
        if (writes == null || !(update.timeline?.limited ?? false)) continue;
        final own = {for (final write in writes) write.eventId};
        final theirs = [...?update.state, ...?update.timeline?.events].any(
          (e) =>
              e.type == EventTypes.RoomPinnedEvents &&
              e.stateKey == '' &&
              !own.contains(e.eventId),
        );
        if (!theirs) continue;
        final past = [
          for (final write in writes)
            if (write.eventId != null && _syncs > write.answeredAfterSyncs + 1)
              write,
        ];
        for (final write in past) {
          write.expiry?.cancel();
          writes.remove(write);
        }
        if (past.isNotEmpty) changed.add(roomId);
      }
    }
    changed.forEach(_changed);
  }

  /// Settles the write the server made [eventId] of, and those before it.
  static bool _arrive(List<_Write> writes, String eventId) {
    final index = writes.lastIndexWhere((write) => write.eventId == eventId);
    if (index < 0) return false;
    for (final write in writes.take(index + 1)) {
      write.expiry?.cancel();
    }
    writes.removeRange(0, index + 1);
    return true;
  }

  /// Changes the pins of [room] by [apply], after whatever is still being
  /// sent. Throws what the server says; the change is then dropped.
  Future<void> change(
    Room room,
    List<String> Function(List<String> pins) apply,
  ) {
    final roomId = room.id;
    final writes = _writes[roomId] ??= [];
    final write = _Write(apply);
    writes.add(write);
    _changed(roomId);
    final sent = (_queues[roomId] ?? Future<void>.value()).then((_) async {
      var next = room.pinnedEventIds;
      for (final earlier in writes) {
        next = earlier.apply(next);
        if (identical(earlier, write)) break;
      }
      try {
        final eventId = await room.setPinnedEvents(next);
        write
          ..eventId = eventId
          ..answeredAfterSyncs = _syncs;
      } catch (_) {
        writes.remove(write);
        _changed(roomId);
        rethrow;
      }
      // Already seen, or the state the room already has: a server that is
      // asked for the state it holds answers with the event it has.
      final state = room.getState(EventTypes.RoomPinnedEvents);
      if ((_seen[roomId]?.contains(write.eventId) ?? false) ||
          (state is Event && state.eventId == write.eventId)) {
        _arrive(writes, write.eventId!);
      } else if (writes.contains(write)) {
        write.expiry = Timer(heldFor, () {
          if (writes.remove(write)) _changed(roomId);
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
