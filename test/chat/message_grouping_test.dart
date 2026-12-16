// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:hardline/features/chat/message_grouping.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';

/// Base instant for readable relative timestamps.
final _t0 = DateTime(2026, 8, 4, 12, 0);

GroupingEvent _msg(String sender, Duration offset) =>
    (senderId: sender, type: EventTypes.Message, timestamp: _t0.add(offset));

GroupingEvent _state(String sender, Duration offset) =>
    (senderId: sender, type: EventTypes.RoomMember, timestamp: _t0.add(offset));

void main() {
  group('computeGroupingFlags', () {
    test('a single event starts a group and gets a date rule', () {
      final flags = computeGroupingFlags([_msg('@a:x', Duration.zero)]);

      expect(flags, hasLength(1));
      expect(flags.single.startsGroup, isTrue);
      expect(flags.single.crossesDay, isTrue);
    });

    test('empty input produces no flags', () {
      expect(computeGroupingFlags([]), isEmpty);
    });

    // This is the test that catches an inverted timeline. The input is
    // newest-first, so index 0 is the LATER message and index 1 the earlier
    // one. The later message must be the continuation.
    test('input is newest-first: index 0 is newer than index 1', () {
      final flags = computeGroupingFlags([
        _msg('@a:x', const Duration(minutes: 1)), // newer
        _msg('@a:x', Duration.zero), // older, and oldest overall
      ]);

      expect(
        flags[0].startsGroup,
        isFalse,
        reason: 'the newer message continues the older one',
      );
      expect(
        flags[1].startsGroup,
        isTrue,
        reason: 'the oldest loaded event always starts a block',
      );
    });

    test('same sender within the window collapses', () {
      final flags = computeGroupingFlags([
        _msg('@a:x', const Duration(minutes: 6)),
        _msg('@a:x', const Duration(minutes: 3)),
        _msg('@a:x', Duration.zero),
      ]);

      expect(flags[0].startsGroup, isFalse);
      expect(flags[1].startsGroup, isFalse);
      expect(flags[2].startsGroup, isTrue); // oldest
    });

    test('a gap longer than the window splits the block', () {
      final flags = computeGroupingFlags([
        _msg('@a:x', kGroupWindow + const Duration(minutes: 1)),
        _msg('@a:x', Duration.zero),
      ]);

      expect(flags[0].startsGroup, isTrue);
    });

    test('a gap exactly at the window still collapses', () {
      final flags = computeGroupingFlags([
        _msg('@a:x', kGroupWindow),
        _msg('@a:x', Duration.zero),
      ]);

      expect(flags[0].startsGroup, isFalse);
    });

    test('a different sender splits the block', () {
      final flags = computeGroupingFlags([
        _msg('@b:x', const Duration(minutes: 1)),
        _msg('@a:x', Duration.zero),
      ]);

      expect(flags[0].startsGroup, isTrue);
    });

    test('a state event breaks the block on both sides', () {
      final flags = computeGroupingFlags([
        _msg('@a:x', const Duration(minutes: 2)),
        _state('@a:x', const Duration(minutes: 1)),
        _msg('@a:x', Duration.zero),
      ]);

      // The message after a state event cannot continue the one before it.
      expect(flags[0].startsGroup, isTrue);
      // The state event itself is not a continuation either.
      expect(flags[1].startsGroup, isTrue);
    });

    test('crossing midnight splits the block and marks the day', () {
      final justAfterMidnight = DateTime(2026, 8, 5, 0, 1);
      final justBefore = DateTime(2026, 8, 4, 23, 59);

      final flags = computeGroupingFlags([
        (
          senderId: '@a:x',
          type: EventTypes.Message,
          timestamp: justAfterMidnight,
        ),
        (senderId: '@a:x', type: EventTypes.Message, timestamp: justBefore),
      ]);

      // Two minutes apart, same sender — only the date boundary splits them.
      expect(flags[0].crossesDay, isTrue);
      expect(flags[0].startsGroup, isTrue);
    });

    test('flags are index-aligned with the input', () {
      final events = [
        _msg('@a:x', const Duration(minutes: 2)),
        _msg('@b:x', const Duration(minutes: 1)),
        _msg('@c:x', Duration.zero),
      ];

      expect(computeGroupingFlags(events), hasLength(events.length));
    });
  });

  group('isRenderableType', () {
    test('messages and the state events worth showing', () {
      expect(isRenderableType(EventTypes.Message), isTrue);
      expect(isRenderableType(EventTypes.RoomMember), isTrue);
      expect(isRenderableType(EventTypes.RoomTopic), isTrue);
      expect(isRenderableType(EventTypes.Encryption), isTrue);
    });

    // A ring badges the room via `m.mentions: {room: true}`. Drawing nothing
    // for it is what produced a red 1 over an apparently empty conversation,
    // with nothing on screen to explain it. Every spelling, because the
    // MSC was renamed twice and clients in the wild still send the old ones.
    test('every spelling of the call ring renders', () {
      for (final type in kRtcRingEventTypes) {
        expect(isRenderableType(type), isTrue, reason: type);
      }
    });

    // The one that must stay excluded. Memberships change on every join, leave
    // and two-minute heartbeat; rendering them would bury the conversation
    // under call bookkeeping the room list already shows.
    test('the call membership stays out of the timeline', () {
      expect(isRenderableType(kCallMemberEventType), isFalse);
    });

    // A decline is drawn on the ring it answers, not as a row of its own.
    test('a decline is not a row', () {
      for (final type in kRtcDeclineEventTypes) {
        expect(isRenderableType(type), isFalse, reason: type);
      }
    });

    // An event the SDK could not decrypt keeps its `m.room.encrypted` type.
    // Hidden, the message vanished without a trace, and a page made only of
    // them left the chat loading forever.
    test('a message that cannot be decrypted gets a row', () {
      expect(isRenderableType(EventTypes.Encrypted), isTrue);
    });

    test('ordinary room noise stays out', () {
      expect(isRenderableType(EventTypes.RoomPowerLevels), isFalse);
      expect(isRenderableType('m.reaction'), isFalse);
      expect(isRenderableType('m.receipt'), isFalse);
    });
  });

  group('memberChangeOf', () {
    test('joining and leaving on one\'s own', () {
      expect(
        memberChangeOf({'membership': 'join'}, null),
        MemberChange.joinLeave,
      );
      expect(
        memberChangeOf({'membership': 'join'}, {'membership': 'invite'}),
        MemberChange.joinLeave,
      );
      expect(
        memberChangeOf({'membership': 'leave'}, {'membership': 'join'}),
        MemberChange.joinLeave,
      );
    });

    test('a kick, a ban, an invite and a rejection are not join/leave', () {
      expect(
        memberChangeOf(
          {'membership': 'leave'},
          {'membership': 'join'},
          bySelf: false,
        ),
        MemberChange.other,
      );
      expect(
        memberChangeOf({'membership': 'ban'}, {'membership': 'join'}),
        MemberChange.other,
      );
      expect(
        memberChangeOf({'membership': 'invite'}, null),
        MemberChange.other,
      );
      expect(
        memberChangeOf({'membership': 'leave'}, {'membership': 'invite'}),
        MemberChange.other,
      );
    });

    test('a new name or picture is a profile change', () {
      expect(
        memberChangeOf(
          {'membership': 'join', 'displayname': 'B'},
          {'membership': 'join', 'displayname': 'A'},
        ),
        MemberChange.profile,
      );
      expect(
        memberChangeOf(
          {'membership': 'join', 'avatar_url': 'mxc://a/2'},
          {'membership': 'join', 'avatar_url': 'mxc://a/1'},
        ),
        MemberChange.profile,
      );
    });
  });
}
