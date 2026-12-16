// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import 'matrix_rtc_membership.dart';
import 'sticky_events.dart';

/// The facts about one event pointing at a ring that [declinersFrom] needs.
///
/// Plain records rather than `Event`s, so the rule can be tested without a
/// `Room`, a `Client` and a database — the same split as `summarizeReactions`.
typedef RingReply = ({String type, String senderId, bool redacted});

/// Who declined a ring, in the order they did, each once.
///
/// Only decline events count: a ring is an `m.reference` target, and other
/// things may reference it too. A redacted decline is withdrawn. The ring's
/// own sender is left out — declining your own call means nothing, and Element
/// does not draw it either.
@visibleForTesting
List<String> declinersFrom(Iterable<RingReply> replies, {String? ringSender}) {
  final seen = <String>{};
  return [
    for (final reply in replies)
      if (kRtcDeclineEventTypes.contains(reply.type) &&
          !reply.redacted &&
          reply.senderId != ringSender &&
          seen.add(reply.senderId))
        reply.senderId,
  ];
}

/// Who declined [ring], read from the timeline's aggregation.
List<String> declinersOf(Event ring, Timeline timeline) {
  final replies = ring.aggregatedEvents(timeline, RelationshipTypes.reference);
  if (replies.isEmpty) return const [];

  final ordered = replies.toList()
    ..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
  return declinersFrom([
    for (final event in ordered)
      (type: event.type, senderId: event.senderId, redacted: event.redacted),
  ], ringSender: ring.senderId);
}

/// Tells the caller that we are not coming.
///
/// Through the room's send path: the MSC asks for a decline to be encrypted in
/// an encrypted room, and the room does that and puts a local echo in the
/// timeline, which is what hides the buttons straight away. Sticky where the
/// homeserver supports it, as Element sends it, so our other devices stop
/// ringing too.
Future<void> declineRing(Event ring) async {
  await sendMaybeSticky(
    ring.room,
    declineContent(ring.eventId),
    type: kDeclineEventType,
    stickyFor: kDeclineStickyFor,
  );
}
