// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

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

/// Whether [receipt] says that the event [eventId], sent at [time], was read.
///
/// It names the newest event that was read, so that event's own time decides:
/// a receipt sent just now while scrolled up in the backlog reads nothing
/// newer. [namedAt] is that time, and only without it does the time the
/// receipt was sent have to do.
bool receiptCovers(
  LatestReceiptStateData receipt, {
  required String eventId,
  required DateTime time,
  required DateTime? namedAt,
}) =>
    receipt.eventId == eventId ||
    !(namedAt ?? receipt.timestamp).isBefore(time);
