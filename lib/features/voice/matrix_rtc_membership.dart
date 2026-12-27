// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// The MatrixRTC call membership state event type, as Element Call writes it.
///
/// Deliberately a literal rather than `EventTypes.GroupCallMember`. That SDK
/// constant is `com.famedly.call.member` — a Famedly-proprietary parallel
/// implementation which no Element client reads or writes. Using it here would
/// produce calls that only this app can see.
const String kCallMemberEventType = 'org.matrix.msc3401.call.member';

/// The MatrixRTC "slot"/application id for ordinary voice+video calls.
const String kCallApplication = 'm.call';

/// Where this client publishes "I have my headphones off".
///
/// Namespaced to Hardline because MatrixRTC does not define it. Deafening is
/// otherwise entirely local — see `LiveKitCallController.setDeafened` — which
/// means nobody else can tell the difference between somebody thinking and
/// somebody not listening, and being told is the whole value of the state.
///
/// Element ignores an unknown key, which is the intended outcome: this is a
/// Hardline-to-Hardline courtesy, not a protocol change. Anything reading it
/// must treat its absence as "not deafened" rather than "unknown", since every
/// other client omits it always.
const String kDeafenedKey = 'io.hardline.deafened';

/// Where this client publishes "my microphone is off".
///
/// Like [kDeafenedKey] a Hardline-to-Hardline courtesy: mute itself only
/// reaches the SFU, so without this somebody who has not joined cannot see it.
/// Absence means "not known to be muted".
const String kMutedKey = 'io.hardline.muted';

/// What this device sends besides its voice: `camera`, `screen`, or neither.
///
/// Like [kDeafenedKey] not in the MSC, and read only from Hardline. Its
/// absence means "this client does not say", which is not the same as an
/// empty list: another app's camera may well be on.
const String kStreamsKey = 'io.hardline.streams';

/// The timeline events a client sends to make everyone else's phone ring.
///
/// Four spellings because the MSC has been renamed twice and clients in the
/// wild still send all of them. This is **not** the membership: a ring is
/// an ordinary timeline event that says "a call is starting, now", and it is
/// what actually produces the unread badge — Element sends it carrying
/// `m.mentions: {room: true}`, so the homeserver's `@room` push rule gives it a
/// highlight tweak and counts it against the room.
///
/// MSC4075 calls the event `m.rtc.invite` now, but that is the *stable* name
/// for when the MSC is merged. Its unstable name, the one to send until then,
/// is still `org.matrix.msc4075.rtc.notification` — the MSC's own unstable
/// prefix table says so, and Element Web, Element Call (matrix-js-sdk) and
/// Element X (ruma) send and read exactly that, checked 2026-12-15. Reading
/// the stable name already is free: every use of this set matches on the type
/// alone.
///
/// A decline is not in here: it is part of the same MSC but it is not a ring,
/// and rendering one as "started a call" would be worse than not rendering it
/// at all. See [kRtcDeclineEventTypes].
const Set<String> kRtcRingEventTypes = {
  'org.matrix.msc4075.rtc.notification',
  'm.rtc.invite',
  'org.matrix.msc4075.call.notify',
  'm.call.notify',
};

/// The ring spelling this client sends.
///
/// One of [kRtcRingEventTypes], which is the read side and stays tolerant of
/// all of them. Writing needs exactly one: the unstable name of `m.rtc.invite`,
/// which is what every Element understands today.
const String kRingEventType = 'org.matrix.msc4075.rtc.notification';

/// The events that say "I am not coming" to a ring (MSC4075, which took
/// them over from MSC4310 — hence the other number in the unstable name).
///
/// A decline is an `m.reference` to the ring it answers. Element draws it on
/// the ring's row ("Bob declined") and, in a direct chat, stops ringing the
/// caller.
const Set<String> kRtcDeclineEventTypes = {
  'org.matrix.msc4310.rtc.decline',
  'm.rtc.decline',
};

/// The decline spelling this client sends. Unstable, like [kRingEventType].
const String kDeclineEventType = 'org.matrix.msc4310.rtc.decline';

/// The MatrixRTC slot an ordinary room call lives in: `<application>#<id>`.
///
/// `ROOM` is the id Element uses for "the room's one call", and what it maps
/// the legacy empty `call_id` (which [kCallApplication] memberships here still
/// publish) to. Rings and declines name the slot so a receiver can tell which
/// call they are about.
const String kCallSlotId = '$kCallApplication#ROOM';

/// The body of a ring for a call starting now.
///
/// `m.mentions: {room: true}` is what makes it count: the homeserver's `@room`
/// push rule gives the event a highlight tweak, which is what actually rings
/// somebody's client and badges the room. Without it the event arrives and
/// nothing happens.
///
/// [membershipEventId] is the caller's own call membership, which the ring
/// references. Element Web drops a ring without that reference ("Could not get
/// referenced membership for notification"), so without it a call started here
/// never showed Element's incoming-call toast.
///
/// [ring] picks `notification_type`: `ring` asks the receiver to ring audibly,
/// `notification` only to notify. The MSC has deprecated the field, but
/// Element X cannot read a ring without it, and Element Call itself still
/// rings in direct chats and only notifies in group rooms — which is what the
/// caller passes here.
///
/// `slot_id` and `msc4354_sticky_key` are the current shape of the MSC. The
/// ring goes out as a sticky event (MSC4354) where the homeserver supports it,
/// keyed on the slot — see [kRingStickyFor]. On a server without sticky events
/// it is an ordinary event and the key is simply carried along, as
/// matrix-js-sdk does too.
///
/// `sender_ts` rather than relying on `origin_server_ts` because that is what
/// MSC4075 defines the lifetime against, and it is what [isRingExpired] reads
/// first.
Map<String, Object?> ringContent({
  required String membershipEventId,
  bool ring = false,
  String intent = 'audio',
  Duration lifetime = kDefaultRingLifetime,
  DateTime? now,
}) => {
  'application': kCallApplication,
  'call_id': '',
  'slot_id': kCallSlotId,
  'msc4354_sticky_key': kCallSlotId,
  'm.relates_to': {'rel_type': 'm.reference', 'event_id': membershipEventId},
  'm.mentions': {'room': true, 'user_ids': <String>[]},
  'notification_type': ring ? 'ring' : 'notification',
  'm.call.intent': intent,
  'lifetime': lifetime.inMilliseconds,
  'sender_ts': (now ?? DateTime.now()).millisecondsSinceEpoch,
};

/// The body of a decline of the ring [ringEventId].
///
/// The sticky key is the ring's event id, as the MSC asks: the decline is sent
/// sticky where the server supports it (see [kDeclineStickyFor]), so the
/// decliner's other devices stop ringing even if they were offline when it was
/// sent.
Map<String, Object?> declineContent(String ringEventId) => {
  'm.relates_to': {'rel_type': 'm.reference', 'event_id': ringEventId},
  'msc4354_sticky_key': ringEventId,
};

/// How long a ring is meant to stand, absent an explicit `lifetime`.
///
/// MSC4075 has the sender state it; Element sends 30 s. A ring is a *doorbell*,
/// not a message — past its lifetime it is describing an event that has already
/// happened, and there is nothing left to answer.
const Duration kDefaultRingLifetime = Duration(seconds: 30);

/// The longest lifetime a receiver honours for a ring (MSC4075, as
/// matrix-js-sdk reads it): two minutes.
const Duration kMaxRingLifetime = Duration(minutes: 2);

/// How far a ring's `sender_ts` may run ahead of its `origin_server_ts` before
/// receivers distrust it (MSC4075, as matrix-js-sdk reads it).
const Duration kMaxRingSenderTsAhead = Duration(seconds: 20);

/// How long a ring with [lifetime] stays sticky (MSC4354).
///
/// A little longer than the lifetime, as Element Call does: the server counts
/// the sticky duration from `origin_server_ts`, receivers count the lifetime
/// from `sender_ts`, and the two may differ by up to [kMaxRingSenderTsAhead].
Duration kRingStickyFor(Duration lifetime) => lifetime + kMaxRingSenderTsAhead;

/// How long a decline stays sticky (MSC4354).
///
/// At least as long as any ring can live, so a decline never runs out while
/// the ring it answers could still ring again. matrix-js-sdk uses the same.
const Duration kDeclineStickyFor = kMaxRingLifetime;

/// Whether a ring has stopped meaning anything.
///
/// True once its own lifetime has run out. Note this deliberately takes the
/// content rather than an `Event`: the ring usually has to be judged from a
/// `/notifications` response, where there is no `Room` to hang an `Event` on.
///
/// `sender_ts` is preferred over the event's `origin_server_ts` because it is
/// what MSC4075 defines the lifetime against, but it is optional, so the
/// caller's timestamp is the fallback.
bool isRingExpired(
  Map<String, Object?> content, {
  required DateTime originServerTs,
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();

  final senderTs = content['sender_ts'];
  final sent = senderTs is int && _isDate(senderTs)
      ? DateTime.fromMillisecondsSinceEpoch(senderTs)
      : originServerTs;

  final lifetimeMs = content['lifetime'];
  final lifetime =
      lifetimeMs is int &&
          lifetimeMs > 0 &&
          lifetimeMs <= _maxMilliseconds - sent.millisecondsSinceEpoch.abs()
      ? Duration(milliseconds: lifetimeMs)
      : kDefaultRingLifetime;

  return reference.difference(sent) > lifetime;
}

/// How long a published membership stays valid, absent an explicit `expires`.
const Duration kDefaultMembershipLifetime = Duration(hours: 4);

/// When a membership published [now] says it began and how long it holds, for
/// a call joined at [since].
///
/// The start stays put for the whole call, as Element keeps it, and only the
/// lifetime grows. A new start reads as a new session: everybody else in an
/// encrypted call would send us their media key again each time we mute.
Map<String, Object?> membershipTimes({
  required DateTime since,
  required DateTime now,
}) {
  final elapsed = now.difference(since);
  return {
    'created_ts': since.millisecondsSinceEpoch,
    'expires':
        ((elapsed.isNegative ? Duration.zero : elapsed) +
                kDefaultMembershipLifetime)
            .inMilliseconds,
  };
}

/// How long after our last heartbeat the server withdraws our membership.
///
/// This is the MSC4140 delay: the withdrawal is scheduled on the homeserver at
/// join time and pushed back every [kDelayedLeaveHeartbeat] while we are alive,
/// so a process that dies without running any code — a Task Manager kill, a
/// power cut — still disappears from the channel about this long afterwards
/// instead of lingering until `expires`.
///
/// Long enough to survive a stalled request or a brief network blip, short
/// enough that nobody is left staring at a participant who is not there. The
/// SDK's own VoIP layer uses 18 s for the same purpose.
const Duration kDelayedLeaveAfter = Duration(seconds: 20);

/// How often the pending withdrawal is pushed back.
///
/// Four heartbeats per delay window, so three can be lost in a row before the
/// server acts. These are POSTs to the delayed-events endpoint, not room
/// events, so unlike the membership itself they cost the timeline nothing.
const Duration kDelayedLeaveHeartbeat = Duration(seconds: 5);

/// Where a call's media is relayed.
///
/// Only LiveKit is modelled: it is what this homeserver deploys and what
/// Element Call uses. An unknown focus type parses to null rather than
/// throwing, so a future backend cannot break the participant list.
@immutable
class LiveKitFocus {
  const LiveKitFocus({required this.serviceUrl, required this.alias});

  /// Base URL of an `lk-jwt-service` deployment.
  final String serviceUrl;

  /// The LiveKit room name, which Element sets to the Matrix room id.
  final String alias;

  static LiveKitFocus? fromJson(Object? json) {
    if (json is! Map) return null;
    if (json['type'] != 'livekit') return null;
    final url = json['livekit_service_url'];
    final alias = json['livekit_alias'];
    if (url is! String || url.isEmpty) return null;
    return LiveKitFocus(serviceUrl: url, alias: alias is String ? alias : '');
  }

  Map<String, Object?> toJson() => {
    'type': 'livekit',
    'livekit_service_url': serviceUrl,
    'livekit_alias': alias,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LiveKitFocus &&
          serviceUrl == other.serviceUrl &&
          alias == other.alias;

  @override
  int get hashCode => Object.hash(serviceUrl, alias);
}

/// The furthest a [DateTime] reaches from 1970. Anything beyond it throws, and
/// the numbers in a ring or a membership are up to whoever sent it.
const _maxMilliseconds = 8640000000000000;

bool _isDate(int milliseconds) =>
    milliseconds >= -_maxMilliseconds && milliseconds <= _maxMilliseconds;

/// One device's presence in a room's call.
///
/// This is the MSC4143 shape: **one membership per state event**, keyed by
/// `_{userId}_{deviceId}_{slotId}`. It is not the older Famedly/MSC3401 shape
/// where a single event held a `memberships: []` array — do not reintroduce
/// that, the two are not interchangeable.
///
/// Every field is parsed defensively. These events come from other people's
/// clients across several implementations and versions, and one malformed
/// event must never take down the room list.
@immutable
class MatrixRtcMembership {
  const MatrixRtcMembership({
    required this.userId,
    required this.deviceId,
    required this.membershipId,
    required this.application,
    required this.createdTs,
    required this.expires,
    required this.focusPreferred,
    required this.intent,
    this.deafened = false,
    this.muted = false,
    this.streams,
  });

  final String userId;
  final String deviceId;

  /// The `membershipID` this participant published.
  ///
  /// Opaque. Older clients default it to `userId:deviceId`, current Element
  /// uses a random UUID — so it identifies a membership but says nothing about
  /// who or which device, and must never be parsed for either.
  final String membershipId;

  /// `m.call` for ordinary calls. Other values are other kinds of session.
  final String application;

  final DateTime createdTs;
  final Duration expires;

  /// The SFUs this participant offered. Joining the same call means reusing one
  /// of these rather than picking our own, or we would end up on a different
  /// server and hear nobody.
  final List<LiveKitFocus> focusPreferred;

  /// `audio` or `video`, per `m.call.intent`. Advisory only.
  final String? intent;

  /// Whether this device has its own playback silenced. See [kDeafenedKey].
  ///
  /// False for every client that does not publish it, which is all of them
  /// except this one.
  final bool deafened;

  /// Whether this device says its microphone is off. See [kMutedKey].
  final bool muted;

  /// `camera` and `screen`, as far as this device says; null when it says
  /// nothing (another client). See [kStreamsKey].
  final Set<String>? streams;

  DateTime get expiresAt => createdTs.add(expires);

  bool get isExpired => DateTime.now().isAfter(expiresAt);

  bool get isCall => application == kCallApplication;

  /// Parses a membership from a state event's content.
  ///
  /// Returns null when the content is empty — **that is how leaving is
  /// represented**. Element clears the content to `{}` rather than redacting
  /// the event, so "has a state event" does not mean "is in the call"; every
  /// membership in a freshly synced room is typically an empty tombstone from
  /// someone who left hours ago.
  static MatrixRtcMembership? fromContent({
    required Map<String, Object?> content,
    required String userId,
    DateTime? sentAt,
  }) {
    if (content.isEmpty) return null;

    final deviceId = content['device_id'];
    if (deviceId is! String || deviceId.isEmpty) return null;

    final application = content['application'];

    final createdRaw = content['created_ts'];
    if (createdRaw is int && !_isDate(createdRaw)) return null;
    final createdTs = createdRaw is int
        ? DateTime.fromMillisecondsSinceEpoch(createdRaw)
        // Some clients omit created_ts on the first publish and rely on the
        // event's origin_server_ts ([sentAt]). Without either, "now" keeps
        // the membership live rather than instantly expiring it — but only as
        // a last resort: it differs on every read, and the call key manager
        // takes a changed timestamp for a new session of that device.
        : sentAt ?? DateTime.now();

    final expiresRaw = content['expires'];
    if (expiresRaw is int && expiresRaw > _maxMilliseconds) return null;
    final expires = expiresRaw is int && expiresRaw > 0
        ? Duration(milliseconds: expiresRaw)
        : kDefaultMembershipLifetime;
    if (expires.inMilliseconds >
        _maxMilliseconds - createdTs.millisecondsSinceEpoch) {
      return null;
    }

    final fociRaw = content['foci_preferred'];
    final foci = <LiveKitFocus>[];
    if (fociRaw is List) {
      for (final entry in fociRaw) {
        final focus = LiveKitFocus.fromJson(entry);
        if (focus != null) foci.add(focus);
      }
    }

    final intent = content['m.call.intent'];
    final membershipId = content['membershipID'];

    return MatrixRtcMembership(
      userId: userId,
      deviceId: deviceId,
      membershipId: membershipId is String ? membershipId : '',
      application: application is String ? application : kCallApplication,
      createdTs: createdTs,
      expires: expires,
      focusPreferred: foci,
      intent: intent is String ? intent : null,
      deafened: content[kDeafenedKey] == true,
      muted: content[kMutedKey] == true,
      streams: switch (content[kStreamsKey]) {
        final List<dynamic> list => {
          for (final s in list)
            if (s == 'camera' || s == 'screen') s as String,
        },
        _ => null,
      },
    );
  }

  /// The state key this membership must be published under.
  ///
  /// The leading underscore marks an MSC3757 "unprotected" per-device key,
  /// which is what lets one user hold several memberships (one per device)
  /// without them overwriting each other.
  static String stateKeyFor({
    required String userId,
    required String deviceId,
    String application = kCallApplication,
  }) => '_${userId}_${deviceId}_$application';

  /// Extracts the user id from a state key, or null if it does not parse.
  ///
  /// **Not proof of anything on its own.** Only room versions with MSC3757
  /// make the server check a `_@user…` key against the sender; in every
  /// version in ordinary use it is just a string any member allowed to send
  /// the event type can write. See [liveMembershipsOf].
  static String? userIdFromStateKey(String stateKey) {
    if (!stateKey.startsWith('_@')) return null;
    // `_@user:server_DEVICEID_m.call` — the user id ends at the first `_`
    // after the server name, and neither user ids nor server names may contain
    // `_`... but device ids and the application may, so scan from the left.
    final rest = stateKey.substring(1);
    final firstUnderscore = rest.indexOf('_');
    if (firstUnderscore <= 0) return null;
    final userId = rest.substring(0, firstUnderscore);
    return userId.contains(':') ? userId : null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MatrixRtcMembership &&
          userId == other.userId &&
          deviceId == other.deviceId &&
          application == other.application &&
          createdTs == other.createdTs &&
          expires == other.expires &&
          intent == other.intent &&
          deafened == other.deafened &&
          muted == other.muted &&
          setEquals(streams, other.streams) &&
          listEquals(focusPreferred, other.focusPreferred);

  @override
  int get hashCode => Object.hash(
    userId,
    deviceId,
    application,
    createdTs,
    expires,
    intent,
    deafened,
    muted,
    streams == null ? null : Object.hashAllUnordered(streams!),
    Object.hashAll(focusPreferred),
  );
}

/// Every live call membership in [room].
///
/// Reads `org.matrix.msc3401.call.member` state directly. Needs no permission
/// and no decryption — state events are never encrypted, which is exactly what
/// makes "see who is in a call without joining" possible.
///
/// Most membership events in a synced room are empty tombstones from people who
/// left, so this filters rather than maps: a room with twenty state events may
/// well have nobody in the call.
List<MatrixRtcMembership> liveMembershipsOf(Room room) {
  final states = room.states[kCallMemberEventType];
  if (states == null || states.isEmpty) return const [];

  final result = <MatrixRtcMembership>[];
  for (final entry in states.entries) {
    // The sender is who this membership belongs to: it is the one part of the
    // event the homeserver vouches for. A `_@user…` state key is only checked
    // against the sender in MSC3757 room versions, so elsewhere any member
    // could publish under somebody else's key — and be shown in the call as
    // them, be sent our media key as them, and ring as them. A key that names
    // a different user than the sender is therefore dropped rather than
    // believed.
    final sender = entry.value.senderId;
    final keyUser = MatrixRtcMembership.userIdFromStateKey(entry.key);
    if (keyUser != null && keyUser != sender) continue;

    // Somebody who left the room, or was removed, can no longer withdraw
    // their membership, so it would stand until it expires. Only a known
    // departure counts: members are loaded lazily, and one this client has
    // not seen yet is no proof of anything.
    final standing = room
        .getState(EventTypes.RoomMember, sender)
        ?.content['membership'];
    if (standing == 'leave' || standing == 'ban') continue;

    final membership = MatrixRtcMembership.fromContent(
      content: entry.value.content,
      userId: sender,
      sentAt: switch (entry.value) {
        final Event event => event.originServerTs,
        _ => null,
      },
    );
    if (membership == null) continue;
    if (!membership.isCall || membership.isExpired) continue;
    result.add(membership);
  }
  return result;
}

/// Whether the arrival of [state] can change who is in [room]'s call.
///
/// A call membership can, and so can somebody with one leaving the room or
/// coming back. Nobody else's member event does: a busy room has plenty, and
/// each one passed on would put off sending the media key to whoever just
/// joined.
bool affectsCallMemberships(Room room, StrippedStateEvent state) {
  if (state.type == kCallMemberEventType) return true;
  if (state.type != EventTypes.RoomMember) return false;
  return room.states[kCallMemberEventType]?.values.any(
        (call) => call.senderId == state.stateKey && call.content.isNotEmpty,
      ) ??
      false;
}
