// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/message_links.dart';
import 'package:hardline/features/chat/message_permalink.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

void main() {
  group('messagePermalink', () {
    test('points at the room id and the event, with via servers', () {
      final link = messagePermalink(
        roomId: '!abc:example.org',
        eventId: r'$ev/ent+1',
        via: ['example.org', 'matrix.org'],
      );

      expect(
        link.toString(),
        'https://matrix.to/#/!abc%3Aexample.org/%24ev%2Fent%2B1'
        '?via=example.org&via=matrix.org',
      );
    });

    test('leaves the query out when there is no server to name', () {
      final link = messagePermalink(roomId: '!a:b', eventId: r'$e');

      expect(link.toString(), 'https://matrix.to/#/!a%3Ab/%24e');
    });

    test('reads back as the same room and message', () {
      final link = messagePermalink(
        roomId: '!abc:example.org',
        eventId: r'$ev/ent+1',
        via: ['example.org'],
      );

      expect(
        parseMatrixTo(link),
        const MatrixToTarget(
          identifier: '!abc:example.org',
          eventId: r'$ev/ent+1',
        ),
      );
    });
  });

  group('permalinkVia', () {
    test('puts the highest-ranked member\'s server first', () {
      final via = permalinkVia(
        members: {
          '@a:big.org': 0,
          '@b:big.org': 0,
          '@c:big.org': 0,
          '@mod:small.org': 100,
          '@d:mid.org': 0,
          '@e:mid.org': 0,
        },
      );

      expect(via, ['small.org', 'big.org', 'mid.org']);
    });

    test('ignores power levels below moderator', () {
      final via = permalinkVia(
        members: {'@a:big.org': 0, '@b:big.org': 0, '@c:small.org': 49},
      );

      expect(via, ['big.org', 'small.org']);
    });

    test('names at most three servers, ties by name', () {
      final via = permalinkVia(
        members: {'@a:d.org': 0, '@a:c.org': 0, '@a:b.org': 0, '@a:a.org': 0},
      );

      expect(via, ['a.org', 'b.org', 'c.org']);
    });

    test('skips IP addresses', () {
      final via = permalinkVia(
        members: {
          '@a:192.168.1.2': 100,
          '@b:[::1]:8448': 0,
          '@c:example.org:8448': 0,
        },
      );

      expect(via, ['example.org:8448']);
    });

    test('skips servers the room ACL bans', () {
      final via = permalinkVia(
        members: {'@a:evil.example': 100, '@b:good.org': 0, '@c:other.net': 0},
        serverAcl: {
          'allow': ['*.org', 'evil.*'],
          'deny': ['evil.example'],
        },
      );

      expect(via, ['good.org']);
    });
  });

  test('permalinkVia puts unconfirmed moderators after joined servers', () {
    final via = permalinkVia(
      members: {'@a:joined.org': 0, '@b:other.org': 0},
      unconfirmedModerators: {
        '@old:defunct.org': 100,
        '@mod:mods.org': 50,
        '@x:joined.org': 100,
      },
    );

    expect(via, ['joined.org', 'other.org', 'defunct.org']);
  });

  group('permalinkForEvent', () {
    Event eventIn(Room room) => Event(
      content: const {'msgtype': MessageTypes.Text, 'body': 'hi'},
      type: EventTypes.Message,
      eventId: r'$1',
      senderId: '@a:example.org',
      originServerTs: DateTime(2026),
      room: room,
    );

    test('names a moderator\'s server even if their member is not loaded', () {
      final client = FakeMatrixClient();
      // Only this account's own member event is held, as after lazy loading.
      final room = client.addRoom(
        '!r:example.org',
        levels: {'@admin:admins.org': 100, '@regular:else.org': 0},
      );

      final link = permalinkForEvent(room, eventIn(room));

      // Not known to be in the room, so after the confirmed server.
      expect(link.fragment, endsWith('?via=example.org&via=admins.org'));
    });

    test('leaves out a moderator who has left', () {
      final client = FakeMatrixClient();
      final room = client.addRoom(
        '!r:example.org',
        levels: {'@admin:admins.org': 100},
      );
      client.member(room.id, '@admin:admins.org', membership: Membership.leave);

      final link = permalinkForEvent(room, eventIn(room));

      expect(link.fragment, endsWith('?via=example.org'));
    });

    test('counts the creator of a version 12 room', () {
      final client = FakeMatrixClient();
      final room = client.addRoom(
        '!r:example.org',
        creator: '@owner:home.org',
        version: '12',
      );

      final link = permalinkForEvent(room, eventIn(room));

      expect(link.fragment, endsWith('?via=example.org&via=home.org'));
    });
  });
}
