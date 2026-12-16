// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/features/voice/sticky_events.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _base = 'https://example.org/_matrix/client/v3';

http.Request _put(String path) =>
    http.Request('PUT', Uri.parse('$_base$path'))..body = '{"a":1}';

void main() {
  group('sendTransactionId', () {
    test('reads the transaction id of a send', () {
      expect(
        sendTransactionId(_put('/rooms/!r%3Ax/send/m.room.encrypted/txn1')),
        'txn1',
      );
    });

    test('ignores everything that is not a send', () {
      expect(sendTransactionId(_put('/rooms/!r/state/m.room.name/')), isNull);
      expect(sendTransactionId(_put('/sendToDevice/m.x/txn1')), isNull);
      expect(
        sendTransactionId(
          http.Request('GET', Uri.parse('$_base/rooms/!r/send/m.x/txn1')),
        ),
        isNull,
      );
    });
  });

  group('StickySendHttpClient', () {
    late StickySends sends;
    late List<http.Request> seen;
    late StickySendHttpClient client;

    setUp(() {
      sends = StickySends.instance..clear();
      seen = [];
      client = StickySendHttpClient(
        MockClient((request) async {
          seen.add(request);
          return http.Response('{"event_id":"\$e"}', 200);
        }),
        sends: sends,
      );
    });

    tearDown(() => sends.clear());

    test('adds the sticky duration to a registered send', () async {
      sends.register('txn1', const Duration(seconds: 50));
      await client.send(_put('/rooms/!r/send/m.room.encrypted/txn1'));

      final request = seen.single;
      expect(request.url.queryParameters, {kStickyDurationParam: '50000'});
      expect(
        request.url.path,
        '/_matrix/client/v3/rooms/!r/send/m.room.encrypted/txn1',
      );
      expect(request.body, '{"a":1}');
    });

    test('leaves other sends alone', () async {
      sends.register('txn1', const Duration(seconds: 50));
      await client.send(_put('/rooms/!r/send/m.room.message/txn2'));
      expect(seen.single.url.queryParameters, isEmpty);
    });

    test('forgets a send once unregistered', () async {
      sends
        ..register('txn1', const Duration(seconds: 50))
        ..unregister('txn1');
      await client.send(_put('/rooms/!r/send/m.room.message/txn1'));
      expect(seen.single.url.queryParameters, isEmpty);
    });

    test('caps the duration at the MSC maximum', () {
      sends.register('txn1', const Duration(hours: 3));
      expect(sends.durationFor('txn1'), kMaxStickyDuration);
    });
  });

  group('sticky durations', () {
    test('a ring outlasts its lifetime by the sender_ts allowance', () {
      expect(kRingStickyFor(kDefaultRingLifetime), const Duration(seconds: 50));
    });

    test('a decline outlasts any ring', () {
      expect(kDeclineStickyFor, greaterThanOrEqualTo(kMaxRingLifetime));
    });
  });
}
