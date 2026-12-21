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

/// What the room recorded about one verification: how it ended, and
/// whether one of our sessions answered it.
@immutable
class VerificationRecord {
  const VerificationRecord({this.end, this.answeredByUs = false});

  /// Null while neither a done nor a cancel has arrived.
  final VerificationEnd? end;

  /// One of our sessions sent a ready or a start. When this computer holds
  /// no request for it, another of our sessions is the one running it.
  final bool answeredByUs;

  @override
  bool operator ==(Object other) =>
      other is VerificationRecord &&
      other.end == end &&
      other.answeredByUs == answeredByUs;

  @override
  int get hashCode => Object.hash(end, answeredByUs);
}

/// The facts about one event referring to a request that
/// [verificationRecordFrom] needs. Plain records, so the rule can be tested
/// without a `Room` — the same split as `declinersFrom`.
typedef VerificationReply = ({
  String type,
  String senderId,
  String? code,
  bool redacted,
});

/// Reads [replies] to a request. A cancel from either side ends it, whatever
/// came before; a done means it went through.
///
/// A cancel wins over a done because the protocol allows one after the
/// other (a side that sent done can still find the other's MAC wrong), never
/// the reverse.
@visibleForTesting
VerificationRecord verificationRecordFrom(
  Iterable<VerificationReply> replies, {
  required String? me,
}) {
  VerificationEnd? end;
  var answeredByUs = false;
  for (final reply in replies) {
    if (reply.redacted) continue;
    switch (reply.type) {
      case EventTypes.KeyVerificationCancel:
        if (end == null || !end.cancelled) {
          end = VerificationEnd.cancelled(by: reply.senderId, code: reply.code);
        }
      case EventTypes.KeyVerificationDone:
        end ??= const VerificationEnd.done();
      case EventTypes.KeyVerificationReady || EventTypes.KeyVerificationStart:
        if (reply.senderId == me) answeredByUs = true;
    }
  }
  return VerificationRecord(end: end, answeredByUs: answeredByUs);
}

/// What the room recorded about the verification [request] started, read
/// from the timeline's aggregation. Every step after the request (ready,
/// start, key, mac, done, cancel) carries an `m.reference` to it.
VerificationRecord verificationRecordOf(Event request, Timeline timeline) {
  final replies = request.aggregatedEvents(
    timeline,
    RelationshipTypes.reference,
  );
  if (replies.isEmpty) return const VerificationRecord();
  final ordered = replies.toList()
    ..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
  return verificationRecordFrom([
    for (final event in ordered)
      (
        type: event.type,
        senderId: event.senderId,
        code: event.content.tryGet<String>('code'),
        redacted: event.redacted,
      ),
  ], me: request.room.client.userID);
}

/// What the row for a request shows.
enum VerificationRowState {
  /// Somebody asked us, and it can still be answered: Decline / Verify.
  open,

  /// Somebody asked us a moment ago and the SDK has not filed the request
  /// yet. It turns into [open] once it has, or [expired] when time runs out.
  arriving,

  /// We asked from this computer, and the other side has not answered yet.
  waiting,

  /// We asked from another of our sessions, or another of our sessions
  /// answered; that one handles it.
  elsewhere,

  /// Between two other people in this room. Nothing for us to do.
  others,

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
/// anything be answered. [liveAtRequest] says that request has not got past
/// its first step: the SDK reuses `waitingAccept` later on, for "waiting for
/// the other side to accept the start". [record] is what the room recorded.
/// [mine] is whether we sent it, [forUs] whether it was addressed to us,
/// [fromThisDevice] whether this computer sent it.
VerificationRowState verificationRowState({
  required bool mine,
  required bool forUs,
  required bool fromThisDevice,
  required KeyVerificationState? live,
  bool liveAtRequest = false,
  VerificationRecord record = const VerificationRecord(),
  required DateTime sent,
  required DateTime now,
}) {
  if (!mine && !forUs) return VerificationRowState.others;
  if (record.end case final end?) {
    return end.cancelled
        ? VerificationRowState.cancelled
        : VerificationRowState.verified;
  }
  final fresh = now.difference(sent) < kVerificationRequestLifetime;
  if (live != null) {
    return switch (live) {
      KeyVerificationState.askAccept when !mine => VerificationRowState.open,
      KeyVerificationState.waitingAccept when mine && liveAtRequest =>
        VerificationRowState.waiting,
      KeyVerificationState.done => VerificationRowState.verified,
      KeyVerificationState.error => VerificationRowState.cancelled,
      _ => VerificationRowState.active,
    };
  }
  if (!fresh) return VerificationRowState.expired;
  if (mine) {
    return fromThisDevice
        // Still a local echo, or just sent: the SDK files it once the server
        // has given it an id.
        ? VerificationRowState.waiting
        : VerificationRowState.elsewhere;
  }
  return record.answeredByUs
      ? VerificationRowState.elsewhere
      : VerificationRowState.arriving;
}
