// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

/// How long the other side may answer an in-room verification request.
///
/// The spec's figure: a request older than ten minutes is to be ignored, and
/// the SDK does exactly that. Measured, like the SDK does, from the event's
/// server timestamp to this computer's clock, so the row and the SDK agree
/// on what is too old even when the clock is off. After it, the row offers a new request instead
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
  const VerificationRecord({
    this.end,
    this.answeredByUs = false,
    this.answeredByThem = false,
  });

  /// Null while neither a done nor a cancel has arrived.
  final VerificationEnd? end;

  /// Another of our sessions sent a ready, so that one is running it.
  final bool answeredByUs;

  /// The other person sent a ready or a start: our own request was
  /// answered, whatever happened to it afterwards.
  final bool answeredByThem;

  @override
  bool operator ==(Object other) =>
      other is VerificationRecord &&
      other.end == end &&
      other.answeredByUs == answeredByUs &&
      other.answeredByThem == answeredByThem;

  @override
  int get hashCode => Object.hash(end, answeredByUs, answeredByThem);
}

/// The facts about one event referring to a request that
/// [verificationRecordFrom] needs. Plain records, so the rule can be tested
/// without a `Room` — the same split as `declinersFrom`.
typedef VerificationReply = ({
  String type,
  String senderId,
  String? fromDevice,
  String? code,
  bool redacted,
});

/// Reads [replies] to a request between [parties]. A cancel from either side ends it, whatever
/// came before; a done means it went through.
///
/// A cancel wins over a done because the protocol allows one after the
/// other (a side that sent done can still find the other's MAC wrong), never
/// the reverse.
@visibleForTesting
VerificationRecord verificationRecordFrom(
  Iterable<VerificationReply> replies, {
  required String? me,
  required String? myDevice,
  required Set<String> parties,
}) {
  VerificationEnd? end;
  var answeredByUs = false;
  var answeredByThem = false;
  for (final reply in replies) {
    // Anybody in a group room can post a reply pointing at the request;
    // only the two people verifying speak for it.
    if (reply.redacted || !parties.contains(reply.senderId)) continue;
    switch (reply.type) {
      case EventTypes.KeyVerificationCancel:
        if (end == null || !end.cancelled) {
          end = VerificationEnd.cancelled(by: reply.senderId, code: reply.code);
        }
      case EventTypes.KeyVerificationDone:
        end ??= const VerificationEnd.done();
      // A ready names the device that sent it. Ours from this computer is
      // the verification running here, not one elsewhere.
      case EventTypes.KeyVerificationReady:
        if (reply.senderId != me) {
          answeredByThem = true;
        } else if (reply.fromDevice != myDevice) {
          answeredByUs = true;
        }
      case EventTypes.KeyVerificationStart:
        if (reply.senderId != me) answeredByThem = true;
    }
  }
  return VerificationRecord(
    end: end,
    answeredByUs: answeredByUs,
    answeredByThem: answeredByThem,
  );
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
  return verificationRecordFrom(
    [
      for (final event in ordered)
        (
          type: event.type,
          senderId: event.senderId,
          fromDevice: event.content.tryGet<String>('from_device'),
          code: event.content.tryGet<String>('code'),
          redacted: event.redacted,
        ),
    ],
    me: request.room.client.userID,
    myDevice: request.room.client.deviceID,
    parties: {request.senderId, ?request.content.tryGet<String>('to')},
  );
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

  /// The room says it went through, but this computer does not trust the
  /// other person's keys (yet): say so, and offer to verify here.
  finishedUntrusted,

  /// Declined, or stopped by either side.
  cancelled,

  /// Our request never left this computer.
  failed,

  /// Our request was answered, but this computer lost track of the
  /// verification before it ended (it restarted meanwhile).
  interrupted,

  /// Nobody answered in time, or this computer can no longer act on it
  /// (it was not running when the request came in).
  expired,
}

/// How long a fresh incoming request may wait for the SDK to file it before
/// the row stops expecting it to. The SDK files requests only as they
/// arrive live: one read back from the store after a restart never is.
const kVerificationFilingGrace = Duration(seconds: 15);

/// Decides [VerificationRowState] from what is known about a request.
///
/// [live] is the SDK's own request, when it still holds one: only then can
/// anything be answered. [liveAtRequest] says that request has not got past
/// its first step: the SDK reuses `waitingAccept` later on, for "waiting for
/// the other side to accept the start". [record] is what the room recorded.
/// [mine] is whether we sent it, [forUs] whether it was addressed to us,
/// [fromThisDevice] whether this computer sent it, [echo] whether it is
/// still our local echo on its way, [failed] whether sending it failed. [otherVerified] is whether we trust the other
/// person's keys now, and [settled] whether [kVerificationFilingGrace] has
/// passed since the row first showed the request.
VerificationRowState verificationRowState({
  required bool mine,
  required bool forUs,
  required bool fromThisDevice,
  required KeyVerificationState? live,
  bool liveAtRequest = false,
  bool echo = false,
  bool failed = false,
  VerificationRecord record = const VerificationRecord(),
  bool otherVerified = false,
  bool settled = false,
  required DateTime sent,
  required DateTime now,
}) {
  if (!mine && !forUs) return VerificationRowState.others;
  if (mine && failed) return VerificationRowState.failed;
  final end = record.end;
  if (end != null && end.cancelled) return VerificationRowState.cancelled;
  // A done event is only a claim, which anybody in the room can post. The
  // shield is green only once the keys really are trusted, or the SDK itself
  // finished the verification here.
  if (live == KeyVerificationState.done || (end != null && otherVerified)) {
    return VerificationRowState.verified;
  }
  final fresh = now.difference(sent) < kVerificationRequestLifetime;
  // Another of our sessions took it. The SDK marks its own copy as an
  // error then (cancel code `m.accepted`), which is not a cancellation.
  if (!mine && record.answeredByUs) {
    // Once it ended, how it ended matters more than where it ran.
    return end != null
        ? VerificationRowState.finishedUntrusted
        : VerificationRowState.elsewhere;
  }
  if (live != null && live != KeyVerificationState.done) {
    // The SDK keeps an unanswered request alive as long as it syncs, so
    // the ten minutes are checked here, not left to it.
    final unanswered =
        (live == KeyVerificationState.askAccept && !mine) ||
        (live == KeyVerificationState.waitingAccept && mine && liveAtRequest);
    if (unanswered) {
      if (!fresh) return VerificationRowState.expired;
      return mine ? VerificationRowState.waiting : VerificationRowState.open;
    }
    return live == KeyVerificationState.error
        ? VerificationRowState.cancelled
        : VerificationRowState.active;
  }
  // Finished somewhere this computer cannot vouch for (another session, or
  // before a restart): neither green nor "did not answer".
  if (end != null) return VerificationRowState.finishedUntrusted;
  // Answered, then nothing more here: not "did not answer".
  if (mine &&
      fromThisDevice &&
      record.answeredByThem &&
      !echo &&
      (settled || !fresh)) {
    return VerificationRowState.interrupted;
  }
  if (!fresh) return VerificationRowState.expired;
  if (mine) {
    if (!fromThisDevice) return VerificationRowState.elsewhere;
    // Sent from here and not filed: still on its way, just sent (the SDK
    // files it a moment after the server answers), or sent before a
    // restart, which the SDK has forgotten.
    return echo || !settled
        ? VerificationRowState.waiting
        : VerificationRowState.expired;
  }
  return settled ? VerificationRowState.expired : VerificationRowState.arriving;
}
