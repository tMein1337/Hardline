// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

/// How long the other side may answer an in-room verification request.
///
/// The spec's figure: a request older than ten minutes is to be ignored, and
/// the SDK does exactly that. After it, the row offers a new request instead
/// of a button that would do nothing.
const kVerificationRequestLifetime = Duration(minutes: 10);

/// Whether [event] is an in-room verification request.
///
/// It travels as an ordinary `m.room.message` whose `msgtype` names it, with
/// a fallback `body` for clients that do not know it. That body is what this
/// list used to draw: "… requested key verification" as plain text, with
/// nothing to click.
bool isVerificationRequest(Event event) =>
    event.type == EventTypes.Message &&
    event.messageType == EventTypes.KeyVerificationRequest;

/// How an in-room verification ended, as the room recorded it.
@immutable
class VerificationEnd {
  const VerificationEnd.done() : cancelled = false, by = null, code = null;
  const VerificationEnd.cancelled({required this.by, this.code})
    : cancelled = true;

  final bool cancelled;

  /// Who cancelled. Null for [VerificationEnd.done].
  final String? by;

  /// The spec's reason, `m.user`, `m.timeout`, `m.mismatched_sas` and so on.
  final String? code;

  @override
  bool operator ==(Object other) =>
      other is VerificationEnd &&
      other.cancelled == cancelled &&
      other.by == by &&
      other.code == code;

  @override
  int get hashCode => Object.hash(cancelled, by, code);
}

/// The facts about one event referring to a request that
/// [verificationEndFrom] needs. Plain records, so the rule can be tested
/// without a `Room` — the same split as `declinersFrom`.
typedef VerificationReply = ({
  String type,
  String senderId,
  String? code,
  bool redacted,
});

/// How the verification ended, judged from the events that refer to its
/// request: a cancel from either side ends it, whatever came before; a done
/// means it went through. Null while neither has arrived.
///
/// A cancel wins over a done because the protocol allows one after the
/// other (a side that sent done can still find the other's MAC wrong), never
/// the reverse.
@visibleForTesting
VerificationEnd? verificationEndFrom(Iterable<VerificationReply> replies) {
  VerificationEnd? end;
  for (final reply in replies) {
    if (reply.redacted) continue;
    if (reply.type == EventTypes.KeyVerificationCancel) {
      return VerificationEnd.cancelled(by: reply.senderId, code: reply.code);
    }
    if (reply.type == EventTypes.KeyVerificationDone) {
      end = const VerificationEnd.done();
    }
  }
  return end;
}

/// How the verification [request] started ended, read from the timeline's
/// aggregation. Every step after the request (ready, start, key, mac, done,
/// cancel) carries an `m.reference` to it.
VerificationEnd? verificationEndOf(Event request, Timeline timeline) {
  final replies = request.aggregatedEvents(
    timeline,
    RelationshipTypes.reference,
  );
  if (replies.isEmpty) return null;
  final ordered = replies.toList()
    ..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
  return verificationEndFrom([
    for (final event in ordered)
      (
        type: event.type,
        senderId: event.senderId,
        code: event.content.tryGet<String>('code'),
        redacted: event.redacted,
      ),
  ]);
}

/// What the row for a request shows.
enum VerificationRowState {
  /// Somebody asked us, and it can still be answered: Decline / Verify.
  open,

  /// We asked from this computer, and the other side has not answered yet.
  waiting,

  /// We asked from another of our sessions; that one handles it.
  elsewhere,

  /// Accepted and running.
  active,

  /// Went through.
  verified,

  /// Declined, or stopped by either side.
  cancelled,

  /// Nobody answered in time, or this computer can no longer act on it
  /// (it was not running when the request came in).
  expired,
}

/// Decides [VerificationRowState] from what is known about a request.
///
/// [live] is the SDK's own request, when it still holds one: only then can
/// anything be answered. [end] is what the room recorded. [mine] is whether
/// we sent it, [fromThisDevice] whether this computer did.
VerificationRowState verificationRowState({
  required bool mine,
  required bool fromThisDevice,
  required KeyVerificationState? live,
  required VerificationEnd? end,
  required DateTime sent,
  required DateTime now,
}) {
  if (end != null) {
    return end.cancelled
        ? VerificationRowState.cancelled
        : VerificationRowState.verified;
  }
  if (live != null) {
    return switch (live) {
      KeyVerificationState.askAccept when !mine => VerificationRowState.open,
      KeyVerificationState.waitingAccept => VerificationRowState.waiting,
      KeyVerificationState.done => VerificationRowState.verified,
      KeyVerificationState.error => VerificationRowState.cancelled,
      _ => VerificationRowState.active,
    };
  }
  final fresh = now.difference(sent) < kVerificationRequestLifetime;
  if (mine && !fromThisDevice && fresh) return VerificationRowState.elsewhere;
  return VerificationRowState.expired;
}
