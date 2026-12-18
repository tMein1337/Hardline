// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/message_links.dart';
import 'package:hardline/features/chat/message_permalink.dart';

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
}
