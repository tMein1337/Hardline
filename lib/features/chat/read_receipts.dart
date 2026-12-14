// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// Somebody else's read receipt, as drawn under a message.
@immutable
class ReadMark {
  const ReadMark({required this.userId, required this.time});

  final String userId;

  /// When they sent the receipt — roughly when they read up to here.
  final DateTime time;

  @override
  bool operator ==(Object other) =>
      other is ReadMark && other.userId == userId && other.time == time;

  @override
  int get hashCode => Object.hash(userId, time);

  @override
  String toString() => 'ReadMark($userId, $time)';
}

/// One event of the loaded timeline, as [placeReadMarks] sees it.
///
/// [rowKey] is the message row the event is drawn as, or null for an event
/// that gets no message row: an edit, a reaction, a redaction, a membership
/// change, call bookkeeping.
typedef ReceiptSlot = ({String eventId, String? rowKey});

/// Which message row each of [receipts] is drawn on.
///
/// A receipt names the newest event somebody has read, and that is often one
/// with no message row of its own — a reaction, an edit, somebody joining. The
/// person has then read every message before it too, so the mark moves down
/// to the nearest older message. Moving it up instead would claim they had
/// read something they may never have seen.
///
/// [events] is newest-first, like `Timeline.events`. A receipt for an event
/// that is not loaded is left out: it is either in history nobody has scrolled
/// to, or newer than anything this client has, and there is no row for it in
/// either case. Within a row the newest receipt comes first.
///
/// Plain records rather than a `Timeline`, for the same reason as
/// `computeGroupingFlags`: a real one needs a `Room`, a `Client` and a
/// database.
Map<String, List<ReadMark>> placeReadMarks({
  required List<ReceiptSlot> events,
  required Map<String, ({String eventId, DateTime time})> receipts,
}) {
  if (receipts.isEmpty) return const {};

  final byEvent = <String, List<ReadMark>>{};
  for (final MapEntry(key: userId, value: receipt) in receipts.entries) {
    (byEvent[receipt.eventId] ??= []).add(
      ReadMark(userId: userId, time: receipt.time),
    );
  }

  final placed = <String, List<ReadMark>>{};
  var pending = <ReadMark>[];
  for (final event in events) {
    final here = byEvent[event.eventId];
    if (here != null) pending.addAll(here);
    final row = event.rowKey;
    if (row == null || pending.isEmpty) continue;
    pending.sort((a, b) => b.time.compareTo(a.time));
    placed[row] = pending;
    pending = [];
  }
  return placed;
}

/// The newest receipt of everybody but us in [room], across the timelines the
/// SDK keeps apart.
///
/// A receipt is sent either unthreaded or for the "main" thread, and a client
/// that understands threads sends the latter. One person can have both, from
/// two different clients; the newer of the two in [order] — newest-first
/// event ids — is what they have actually read up to. When neither is loaded the
/// later timestamp decides.
Map<String, ({String eventId, DateTime time})> othersReceipts(
  Room room,
  List<String> order,
) {
  final state = room.receiptState;
  final global = state.global.otherUsers;
  final main = state.mainThread?.otherUsers ?? const {};
  if (global.isEmpty && main.isEmpty) return const {};

  final position = <String, int>{
    for (final (index, id) in order.indexed) id: index,
  };
  final own = room.client.userID;

  final result = <String, ({String eventId, DateTime time})>{};
  for (final userId in {...global.keys, ...main.keys}) {
    if (userId == own) continue;
    final a = global[userId];
    final b = main[userId];
    final LatestReceiptStateData pick;
    if (a == null || b == null) {
      pick = (a ?? b)!;
    } else {
      final pa = position[a.eventId];
      final pb = position[b.eventId];
      pick = pa != null && pb != null
          ? (pa <= pb ? a : b)
          : pa != null
          ? a
          : pb != null
          ? b
          : (a.ts >= b.ts ? a : b);
    }
    result[userId] = (eventId: pick.eventId, time: pick.timestamp);
  }
  return result;
}
