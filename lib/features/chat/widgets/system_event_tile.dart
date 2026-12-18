// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../message_grouping.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/util/time_format.dart';
import '../../../theme/theme_context.dart';
import '../../voice/join_voice_action.dart';
import '../../voice/matrix_rtc_membership.dart';
import '../../voice/ring_declines.dart';
import '../../voice/voice_joinability.dart';
import '../../voice/voice_participants_provider.dart';
import '../../../core/util/display_name.dart';
import '../../activity/activity_navigation.dart';
import '../../rooms/room_upgrade.dart';
import '../../../l10n/l10n.dart';
import '../../../l10n/matrix_localizations.dart';
import '../../voice/calls_available.dart';

const _localizations = HardlineMatrixLocalizations();

/// Muted one-liner for joins, leaves, topic changes and similar.
class SystemEventTile extends ConsumerWidget {
  const SystemEventTile({
    super.key,
    required this.event,
    this.declinedBy = const [],
  });

  final Event event;

  /// For a call ring: who declined it. See `SystemItem.declinedBy`.
  final List<String> declinedBy;

  bool get _isRing => kRtcRingEventTypes.contains(event.type);

  /// A message the SDK could not decrypt. See `isRenderableType`.
  bool get _isUndecryptable => event.type == EventTypes.Encrypted;

  bool get _isBeacon =>
      event.type == kBeaconInfoType || event.type == kBeaconInfoStableType;

  /// Live location from a phone: who, and whether it is still going. The
  /// positions themselves arrive as separate events and are not drawn.
  static String _beaconText(Event event) {
    final who = displaySafeName(
      event.senderFromMemoryOrFallback.calcDisplayname(),
    );
    final live = event.content['live'] == true;
    final until = beaconEnd(event.originServerTs, event.content['timeout']);
    if (!live || (until != null && until.isBefore(DateTime.now()))) {
      return l10n.whoSharedTheirLive(who);
    }
    return until == null
        ? l10n.sharingLiveLocation(who)
        : l10n.sharingLiveLocationUntil(who, formatClockTime(until.toLocal()));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final metrics = context.metrics;

    // Whether the call this row announced is still going on.
    //
    // There is no "call ended" event to render — MatrixRTC has none, and
    // inventing one would mean every client in the room racing to decide who
    // was last out and Element showing the loser's attempt as an unknown
    // event. The end of a call is not a thing that happens, it is a thing that
    // stops happening, so it is read from the same live membership state the
    // channel list is drawn from rather than from the timeline.
    //
    // Only asked for a ring, and only for the newest one: an old ring is
    // history whatever is happening now.
    final participants = _isRing
        ? ref.watch(voiceParticipantsProvider(event.roomId ?? ''))
        : null;
    final live =
        _isRing &&
        !isRingExpired(event.content, originServerTs: event.originServerTs) &&
        (participants?.isNotEmpty ?? false);

    // Somebody else's ring, still ringing, for a call we are not in and have
    // not already turned down: the row is where it can be answered. Declining
    // tells the caller — Element shows it on the ring and, in a direct chat,
    // stops ringing them.
    final me = event.room.client.userID;
    final answerable =
        live &&
        event.senderId != me &&
        !declinedBy.contains(me) &&
        !(participants?.items.any((participant) => participant.isSelf) ??
            false);

    final text = _isUndecryptable
        // The SDK's own phrasing is "Could not decrypt message: " plus the
        // exception, which names neither the sender nor anything a reader
        // can act on.
        ? l10n.undecryptableMessageFrom(
            displaySafeName(event.senderFromMemoryOrFallback.calcDisplayname()),
          )
        : _isBeacon
        ? _beaconText(event)
        : _isRing
        // The SDK has no phrasing for this — it would render "Unknown event
        // org.matrix.msc4075.rtc.notification" — and unlike a member event the
        // body carries no actor, so the name is prefixed here.
        //
        // Deliberately not "video call" or "audio call" even though the ring
        // carries `m.call.intent`: it is regularly the opposite of what the
        // sender's own call membership then advertises, so naming it would be
        // confidently wrong about half the time.
        //
        // The tense matters. Scrolling past "started a call" from three hours
        // ago reads as though one is happening, which is the complaint that a
        // timeline says nothing about calls ending: it was not that the row
        // was missing, it was that the row never stopped being present tense.
        ? _ringText(event, live: live, declinedBy: declinedBy)
        // The SDK phrases the rest ("Alice joined the chat"), actor included.
        : event.calcLocalizedBodyFallback(
            _localizations,
            withSenderNamePrefix: false,
            hideReply: true,
            hideEdit: true,
            plaintextBody: true,
          );

    final line = Text.rich(
      TextSpan(
        children: [
          TextSpan(text: text, style: context.text.systemEvent),
          const TextSpan(text: '  '),
          TextSpan(
            text: formatClockTime(event.originServerTs.toLocal()),
            style: context.text.timestamp.copyWith(
              fontSize: context.text.sized(11),
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: metrics.contentPadding,
        vertical: 2,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: metrics.avatarSize,
            child: Icon(
              _isRing ? Icons.call : _iconFor(event.type),
              size: 16,
              // Tinted like every other call affordance in the app. A call
              // starting is worth spotting while scrolling past, where a topic
              // change is not.
              // Green only while it is worth joining. A finished call is
              // history, and history is drawn like the rest of it.
              color: live ? colors.voiceConnected : colors.textFaint,
            ),
          ),
          SizedBox(width: metrics.avatarGutter),
          Expanded(child: line),
          if (answerable && callsAvailable) ...[
            TextButton(
              key: const Key('ring_join'),
              onPressed: () => joinVoiceCall(
                context,
                event.room.id,
                joinabilityOf(event.room),
              ),
              child: Text(l10n.join),
            ),
            TextButton(
              key: const Key('ring_decline'),
              onPressed: () => _decline(event),
              child: Text(l10n.decline, style: TextStyle(color: colors.danger)),
            ),
          ],
          // An upgraded room says where it went; the way there belongs on
          // the row that says so.
          if (event.type == EventTypes.RoomTombstone)
            TextButton(
              key: const Key('tombstone_follow'),
              onPressed: () => followTombstone(context, event.room),
              child: Text(l10n.goNewRoom),
            ),
          // And the room it replaced, where the older messages are.
          if (_predecessorOf(event) case final old?
              when event.room.client.getRoomById(old)?.membership ==
                  Membership.join)
            TextButton(
              key: const Key('predecessor_open'),
              onPressed: () => openRoom(ref, old),
              child: Text(l10n.olderMessages),
            ),
        ],
      ),
    );
  }

  /// "Alice started a call", "Alice called", and who declined it after.
  ///
  /// The tense matters. Scrolling past "started a call" from three hours ago
  /// reads as though one is happening, which is the complaint that a timeline
  /// says nothing about calls ending: it was not that the row was missing, it
  /// was that the row never stopped being present tense.
  static String _ringText(
    Event event, {
    required bool live,
    required List<String> declinedBy,
  }) {
    String nameOf(String userId) => displaySafeName(
      event.room.unsafeGetUserFromMemoryOrFallback(userId).calcDisplayname(),
    );

    final caller = nameOf(event.senderId);
    final call = live ? l10n.whoStartedCall(caller) : l10n.whoCalled(caller);
    if (declinedBy.isEmpty) return call;
    return '$call · ${l10n.whoDeclined(declinedBy.map(nameOf).join(', '))}';
  }

  static Future<void> _decline(Event ring) async {
    try {
      await declineRing(ring);
    } catch (error, stack) {
      debugPrint('[voice] could not decline ${ring.eventId}: $error\n$stack');
    }
  }

  static String? _predecessorOf(Event event) {
    if (event.type != EventTypes.RoomCreate) return null;
    final predecessor = event.content['predecessor'];
    // Anyone can write a create event; a non-string here must not throw.
    if (predecessor is! Map) return null;
    final roomId = predecessor['room_id'];
    return roomId is String ? roomId : null;
  }

  static IconData _iconFor(String type) => switch (type) {
    EventTypes.RoomMember => Icons.person_add_alt,
    EventTypes.RoomName || EventTypes.RoomAvatar => Icons.edit_outlined,
    EventTypes.RoomTopic => Icons.subject,
    EventTypes.Encryption => Icons.lock_outline,
    EventTypes.Encrypted => Icons.key_off_outlined,
    EventTypes.RoomCreate => Icons.auto_awesome,
    kBeaconInfoType || kBeaconInfoStableType => Icons.my_location,
    _ => Icons.info_outline,
  };
}

/// When a live location shared at [start] with [timeout] (milliseconds, as
/// sent) runs out, or null when the event gives no usable end.
///
/// The timeout comes from whoever sent the event: one beyond what [DateTime]
/// can hold would throw from `add` in the middle of a build. Anything past a
/// year is treated as no end at all, and so is a negative or non-integer one.
DateTime? beaconEnd(DateTime start, Object? timeout) {
  if (timeout is! int || timeout < 0 || timeout > _beaconTimeoutCap) {
    return null;
  }
  return start.add(Duration(milliseconds: timeout));
}

const _beaconTimeoutCap = 366 * Duration.millisecondsPerDay;
