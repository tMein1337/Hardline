// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// What a receipt calls everything outside threads.
const kMainThread = 'main';

/// The timeline [event] is in, as a receipt names it: its thread's root, or
/// [kMainThread], where the root itself is too.
///
/// Not for edits, which only say what they replace.
String threadIdOf(Event event) =>
    event.relationshipType == RelationshipTypes.thread
    ? event.relationshipEventId ?? kMainThread
    : kMainThread;

/// Your own read receipts in [room], from any device, that reach [thread].
///
/// The SDK keeps receipts apart by timeline. Unthreaded ones cover everything,
/// and they are what Hardline sends. A client that knows threads, such as
/// Element, sends one for the main timeline or for a single thread instead.
/// Without a [thread], because it is not known, only the unthreaded ones count.
///
/// Public and private ones are both here, as another client may send only one
/// kind and the SDK's `latestOwnReceipt` can prefer an old private one.
List<LatestReceiptStateData> ownReceipts(Room room, String? thread) {
  final state = room.receiptState;
  final scoped = switch (thread) {
    null => null,
    kMainThread => state.mainThread,
    _ => state.byThread[thread],
  };
  return [
    for (final timeline in [state.global, ?scoped]) ...[
      ?timeline.ownPublic,
      ?timeline.ownPrivate,
    ],
  ];
}

/// Something that may have been read on another device.
typedef MaybeRead = ({
  String eventId,
  String roomId,
  DateTime time,

  /// See [threadIdOf]. Null when it is not known: [threadFrom] says.
  String? thread,

  /// The event whose thread this is in: itself, or what a reaction is on.
  String threadFrom,
  bool isReaction,
});

/// Finds out what your own receipts from other devices cover.
///
/// A receipt names the newest event that was read, so the order of the
/// timeline decides, not when the receipt was sent: one sent just now while
/// scrolled up in the backlog reads nothing newer.
class ReadElsewhere {
  ReadElsewhere(this._client);

  final Client _client;

  /// What was asked of the server or the store before, by event id.
  final _found = <String, Future<({DateTime sentAt, String thread})?>>{};

  /// The receipts each event was last checked against, to no avail.
  final _checked = <String, String>{};

  /// Calls [onRead] with the id of each of [items] that was read.
  Future<void> check(
    Iterable<MaybeRead> items,
    void Function(String eventId) onRead,
  ) async {
    final orders = <String, Future<List<String>>>{};
    // Side by side, so that one waiting for the server holds up no other.
    await Future.wait([
      for (final item in items)
        () async {
          try {
            if (await _isRead(item, orders)) onRead(item.eventId);
          } catch (error) {
            debugPrint('Could not check receipts for ${item.eventId}: $error');
          }
        }(),
    ]);
  }

  Future<bool> _isRead(
    MaybeRead item,
    Map<String, Future<List<String>>> orders,
  ) async {
    final room = _client.getRoomById(item.roomId);
    if (room == null) return false;

    // Every sync asks, and hardly any brings a receipt.
    final now = _fingerprint(room);
    if (now.isEmpty || _checked[item.eventId] == now) return false;

    final thread = item.thread ?? (await _find(room, item.threadFrom))?.thread;
    final receipts = ownReceipts(room, thread);
    var settled = true;
    if (receipts.isNotEmpty) {
      final order = await (orders[room.id] ??= _order(room));
      final own = order.indexOf(item.eventId);
      for (final receipt in receipts) {
        if (receipt.eventId == item.eventId) return true;
        // Other clients put no receipt on a reaction, so for one it has to do
        // that its room was read after it came.
        if (item.isReaction && !receipt.timestamp.isBefore(item.time)) {
          return true;
        }
        final named = order.indexOf(receipt.eventId);
        if (named >= 0) {
          // Newest first. What is not there is from before a gap.
          if (own < 0 || named <= own) return true;
        } else if (own >= 0) {
          // Older than what is stored, or not here yet: ask again.
          settled = false;
        } else {
          // Both from before a gap: only their times are left to compare.
          final sentAt = (await _find(room, receipt.eventId))?.sentAt;
          if (sentAt != null && !sentAt.isBefore(item.time)) return true;
        }
      }
    }
    if (settled) _checked[item.eventId] = now;
    return false;
  }

  /// The stored timeline of [room], newest first.
  ///
  /// In a transaction, so that it waits for a sync being stored: a read in
  /// the middle of one can put the old list back into the store's cache.
  Future<List<String>> _order(Room room) async {
    var ids = const <String>[];
    await _client.database.transaction(() async {
      ids = await _client.database.getEventIdList(room);
    });
    return ids;
  }

  Future<({DateTime sentAt, String thread})?> _find(
    Room room,
    String eventId,
  ) => _found[eventId] ??= () async {
    try {
      final event = await room.getEventById(eventId);
      if (event != null) {
        return (sentAt: event.originServerTs, thread: threadIdOf(event));
      }
    } catch (error) {
      debugPrint('Could not look up $eventId: $error');
    }
    // Asked again with the next receipt.
    unawaited(_found.remove(eventId));
    return null;
  }();

  static String _fingerprint(Room room) {
    final state = room.receiptState;
    return [
      for (final timeline in [
        state.global,
        ?state.mainThread,
        ...state.byThread.values,
      ])
        for (final receipt in [?timeline.ownPublic, ?timeline.ownPrivate])
          '${receipt.eventId} ${receipt.ts}',
    ].join(' ');
  }
}
