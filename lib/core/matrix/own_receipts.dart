// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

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

  /// Whether a sync brought it, so that it was stored in the timeline once.
  bool synced,
});

typedef _Found = ({DateTime sentAt, String thread, bool isMine});

/// An event could not be looked up for now.
class _TryLater implements Exception {}

/// Finds out what your own receipts from other devices cover.
///
/// A receipt names the newest event that was read, so the order of the
/// timeline decides, not when the receipt was sent: one sent just now while
/// scrolled up in the backlog reads nothing newer.
class ReadElsewhere {
  ReadElsewhere(this._client, {this.now = DateTime.now});

  final Client _client;

  @visibleForTesting
  final DateTime Function() now;

  /// What was asked of the server or the store before, by event id.
  final _found = <String, Future<_Found?>>{};

  /// Lookups that failed, how often, and when to try again.
  final _failed = <String, ({int times, DateTime retry})>{};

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
    final state = _fingerprint(room);
    if (state.isEmpty || _checked[item.eventId] == state) return false;

    var settled = true;
    var thread = item.thread;
    if (thread == null) {
      try {
        thread = (await _find(room, item.threadFrom))?.thread;
      } on _TryLater {
        // Unthreaded receipts count all the same.
        settled = false;
      }
    }
    final receipts = ownReceipts(room, thread);
    if (receipts.isNotEmpty) {
      final order = await (orders[room.id] ??= _order(room));
      final own = order.indexOf(item.eventId);
      final byTime = <String>{};
      final mineByTime = <String>{};
      for (final receipt in receipts) {
        if (receipt.eventId == item.eventId) return true;
        // Other clients put no receipt on a reaction, so for one it has to do
        // that its room was read after it came.
        if (item.isReaction && !receipt.timestamp.isBefore(item.time)) {
          return true;
        }
        final named = order.indexOf(receipt.eventId);
        if (own >= 0) {
          // Newest first.
          if (named >= 0 && named <= own) return true;
          // Older than what is stored, or not here yet: ask again.
          if (named < 0) settled = false;
          // The SDK stores what you send here as the newest, even if the next
          // sync brings something that was sent before it.
          if (named > own) mineByTime.add(receipt.eventId);
          continue;
        }
        // What a sync brought and is not there any more is from before a gap.
        // The rest may be newer than anything stored.
        if (named >= 0 && item.synced) return true;
        if (named >= 0) settled = false;
        byTime.add(receipt.eventId);
      }
      // Only the times are left to compare. Last, as it may take the server,
      // and each for itself, as one that fails says nothing about the others.
      //
      // One that is gone from the server, as after a purge, reads nothing: what
      // was newer would be lost, and what was older is gone as well.
      for (final named in {...byTime, ...mineByTime}) {
        try {
          final event = await _find(room, named);
          if (event == null) continue;
          if (!event.isMine && !byTime.contains(named)) continue;
          if (!event.sentAt.isBefore(item.time)) return true;
        } on _TryLater {
          settled = false;
        }
      }
    }
    if (settled) _checked[item.eventId] = state;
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

  /// Null if the event is gone for good. Throws [_TryLater] if the server
  /// could not be asked, and then does not ask again for a while.
  Future<_Found?> _find(Room room, String eventId) {
    final failed = _failed[eventId];
    if (failed != null && now().isBefore(failed.retry)) {
      return Future.error(_TryLater());
    }
    return _found[eventId] ??= () async {
      try {
        final event = await room.getEventById(eventId);
        _failed.remove(eventId);
        if (event == null) return null;
        return (
          sentAt: event.originServerTs,
          thread: threadIdOf(event),
          isMine: event.senderId == _client.userID,
        );
      } catch (error) {
        debugPrint('Could not look up $eventId: $error');
        unawaited(_found.remove(eventId));
        final times = failed?.times ?? 0;
        _failed[eventId] = (
          times: times + 1,
          // One minute, doubling to about an hour.
          retry: now().add(Duration(minutes: 1 << min(times, 6))),
        );
        throw _TryLater();
      }
    }();
  }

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
