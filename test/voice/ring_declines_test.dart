// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/features/voice/ring_declines.dart';

RingReply _reply(
  String sender, {
  String type = kDeclineEventType,
  bool redacted = false,
}) => (type: type, senderId: sender, redacted: redacted);

void main() {
  group('ringContent', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);

    // The shape Element Web, Element Call and Element X read today
    // (matrix-js-sdk `sendCallNotify`, ruma `RtcNotificationEventContent`).
    test('carries what Element needs to ring', () {
      final content = ringContent(membershipEventId: r'$member', now: now);

      // Element Web drops a ring without this reference.
      expect(content['m.relates_to'], {
        'rel_type': 'm.reference',
        'event_id': r'$member',
      });
      // Element X cannot parse a ring without it.
      expect(content['notification_type'], 'notification');
      expect(content['slot_id'], 'm.call#ROOM');
      expect(content['msc4354_sticky_key'], content['slot_id']);
      expect(content['m.mentions'], {'room': true, 'user_ids': <String>[]});
      expect(content['sender_ts'], now.millisecondsSinceEpoch);
      expect(content['lifetime'], kDefaultRingLifetime.inMilliseconds);
    });

    test('rings audibly only when asked to', () {
      expect(
        ringContent(membershipEventId: r'$m', ring: true)['notification_type'],
        'ring',
      );
    });

    // The MSC's stable name is `m.rtc.invite`; until it is merged the
    // unstable name is still the old one, and that is what Element reads.
    test('is sent under the unstable name, and read under both', () {
      expect(kRingEventType, 'org.matrix.msc4075.rtc.notification');
      expect(kRtcRingEventTypes, contains(kRingEventType));
      expect(kRtcRingEventTypes, contains('m.rtc.invite'));
    });
  });

  group('declineContent', () {
    test('references the ring, keyed on its event id', () {
      expect(declineContent(r'$ring'), {
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': r'$ring'},
        'msc4354_sticky_key': r'$ring',
      });
    });

    test('is sent under the unstable name, and read under both', () {
      expect(kDeclineEventType, 'org.matrix.msc4310.rtc.decline');
      expect(kRtcDeclineEventTypes, contains(kDeclineEventType));
      expect(kRtcDeclineEventTypes, contains('m.rtc.decline'));
      // A decline is not a ring and must never render as one.
      expect(kRtcRingEventTypes.intersection(kRtcDeclineEventTypes), isEmpty);
    });
  });

  group('declinersFrom', () {
    test('everybody who declined, in order, each once', () {
      expect(
        declinersFrom([
          _reply('@bob:x'),
          _reply('@carol:x', type: 'm.rtc.decline'),
          _reply('@bob:x'),
        ]),
        ['@bob:x', '@carol:x'],
      );
    });

    test('other references to the ring are not declines', () {
      expect(
        declinersFrom([_reply('@bob:x', type: 'm.room.message')]),
        isEmpty,
      );
    });

    test('a redacted decline is withdrawn', () {
      expect(declinersFrom([_reply('@bob:x', redacted: true)]), isEmpty);
    });

    test('the caller cannot decline their own call', () {
      expect(
        declinersFrom([
          _reply('@alice:x'),
          _reply('@bob:x'),
        ], ringSender: '@alice:x'),
        ['@bob:x'],
      );
    });
  });
}
