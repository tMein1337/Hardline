// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:matrix/matrix.dart';

/// The thread [event] is in, as its root's id. Null in the main timeline,
/// where a thread's root itself also is.
String? threadOf(Event event) =>
    event.relationshipType == RelationshipTypes.thread
    ? event.relationshipEventId
    : null;

/// When you last read [room], on any device, in milliseconds since the epoch;
/// 0 if never. In [thread], or in the main timeline without one.
///
/// The SDK keeps receipts apart by timeline, and `Room.hasNewMessages` only
/// looks at the unthreaded ones. Those cover everything, and they are what
/// Hardline sends. A client that knows threads, such as Element, sends one for
/// the "main" thread or for a single thread instead.
///
/// Public and private receipts are compared here as well, because another
/// client may send only one kind, and `latestOwnReceipt` prefers an old
/// private one when it does not know the event of a newer public one.
int ownReadAt(Room room, {String? thread}) {
  final state = room.receiptState;
  final scoped = thread == null ? state.mainThread : state.byThread[thread];
  return [
    0,
    for (final timeline in [state.global, ?scoped]) ...[
      ?timeline.ownPublic?.ts,
      ?timeline.ownPrivate?.ts,
      ?timeline.latestOwnReceipt?.ts,
    ],
  ].reduce(max);
}

/// `Room.hasNewMessages`, but also counting what was read in a client that
/// sends threaded receipts.
bool hasUnseenMessages(Room room) {
  final last = room.lastEvent;
  return last != null &&
      room.hasNewMessages &&
      ownReadAt(room, thread: threadOf(last)) <
          last.originServerTs.millisecondsSinceEpoch;
}
