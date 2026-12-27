// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/own_receipts.dart';
import 'package:matrix/matrix.dart';

import '../../support/fake_matrix.dart';

const _room = '!room:example.org';

void main() {
  LatestReceiptStateData at(int ts) => LatestReceiptStateData('\$$ts', ts);
  DateTime time(int ts) => DateTime.fromMillisecondsSinceEpoch(ts);

  test('receipts reach their own timeline, unthreaded ones reach all', () {
    final client = FakeMatrixClient()
      ..addRoom(_room, name: 'General', members: ['@friend:example.org']);
    final room = client.getRoomById(_room)!
      ..receiptState = LatestReceiptState(
        global: LatestReceiptStateForTimeline.empty()
          ..ownPublic = at(1)
          ..ownPrivate = at(2),
        mainThread: LatestReceiptStateForTimeline.empty()..ownPublic = at(3),
        byThread: {
          r'$root': LatestReceiptStateForTimeline.empty()..ownPrivate = at(4),
        },
      );
    List<int> reach(String? thread) => [
      for (final r in ownReceipts(room, thread)) r.ts,
    ];
    expect(reach(kMainThread), [1, 2, 3]);
    expect(reach(r'$root'), [1, 2, 4]);
    expect(reach(r'$other'), [1, 2]);
    expect(reach(null), [1, 2]);
  });

  group('ReadElsewhere', () {
    late FakeMatrixClient client;
    late Room room;
    late ReadElsewhere elsewhere;

    setUp(() {
      client = FakeMatrixClient()
        ..addRoom(_room, name: 'General', members: ['@friend:example.org']);
      room = client.getRoomById(_room)!;
      elsewhere = ReadElsewhere(client);
    });

    void receipt(String id, int ts) => room.receiptState = LatestReceiptState(
      global: LatestReceiptStateForTimeline.empty(),
      mainThread: LatestReceiptStateForTimeline.empty()
        ..ownPublic = LatestReceiptStateData(id, ts),
    );
    void stored(String id, int ts, {String sender = '@friend:example.org'}) =>
        client.storedEvent(
          Event(
            content: {'msgtype': 'm.text', 'body': id},
            type: EventTypes.Message,
            eventId: id,
            senderId: sender,
            originServerTs: time(ts),
            room: room,
          ),
        );
    Future<bool> read(
      String id,
      int ts, {
      bool isReaction = false,
      bool synced = true,
    }) async {
      var read = false;
      await elsewhere.check([
        (
          eventId: id,
          roomId: _room,
          time: time(ts),
          thread: kMainThread,
          threadFrom: id,
          isReaction: isReaction,
          synced: synced,
        ),
      ], (_) => read = true);
      return read;
    }

    test('the stored order decides, whatever the clocks say', () async {
      client.storedOrder([r'$new', r'$named', r'$old']);
      receipt(r'$named', 50);
      expect(await read(r'$old', 99), isTrue);
      expect(await read(r'$named', 99), isTrue);
      expect(await read(r'$new', 1), isFalse);
    });

    test('what is no longer stored is older than what is', () async {
      client.storedOrder([r'$named']);
      receipt(r'$named', 50);
      expect(await read(r'$gone', 99), isTrue);
    });

    test('what the backfill found may be newer than the store', () async {
      stored(r'$named', 20);
      client.storedOrder([r'$named']);
      receipt(r'$named', 90);
      expect(await read(r'$older', 10, synced: false), isTrue);
      expect(await read(r'$newer', 30, synced: false), isFalse);
    });

    test('a failed lookup is tried again, but not with every sync', () async {
      var asked = 0;
      client.holdEvents(() {
        asked++;
        return Future.error(StateError('offline'));
      });
      receipt(r'$named', 90);
      var now = DateTime(2026);
      elsewhere = ReadElsewhere(client, now: () => now);
      expect(await read(r'$earlier', 10), isFalse);
      expect(await read(r'$earlier', 10), isFalse);
      expect(asked, 1);

      client.holdEvents(null);
      stored(r'$named', 20);
      now = now.add(const Duration(minutes: 2));
      expect(await read(r'$earlier', 10), isTrue);
    });

    test('a failed lookup does not hold up another receipt', () async {
      client.holdEvents(() => Future.error(StateError('offline')));
      client.storedOrder([r'$new']);
      receipt(r'$new', 90);
      room.receiptState.global.ownPrivate = at(5);
      expect(await read(r'$gone', 10), isTrue);
    });

    test('your own message may be stored too early', () async {
      stored(r'$mine', 20, sender: '@me:example.org');
      client.storedOrder([r'$mention', r'$mine']);
      receipt(r'$mine', 90);
      expect(await read(r'$mention', 10), isTrue);
      client.storedOrder([r'$later', r'$mine']);
      expect(await read(r'$later', 30), isFalse);
    });

    test('an event gone from the server reads nothing', () async {
      receipt(r'$purged', 90);
      expect(await read(r'$mention', 10), isFalse);
    });

    test('an event that arrives after its receipt still counts', () async {
      client.storedOrder([r'$mention']);
      receipt(r'$named', 50);
      expect(await read(r'$mention', 10), isFalse);
      client.storedOrder([r'$named', r'$mention']);
      expect(await read(r'$mention', 10), isTrue);
    });

    test('before a gap the time of the named event decides', () async {
      stored(r'$named', 20);
      receipt(r'$named', 90);
      expect(await read(r'$earlier', 10), isTrue);
      expect(await read(r'$later', 30), isFalse);
    });

    test('a reaction is read once its room is', () async {
      client.storedOrder([r'$reaction', r'$named']);
      receipt(r'$named', 50);
      expect(await read(r'$reaction', 40, isReaction: true), isTrue);
      expect(await read(r'$reaction', 60, isReaction: true), isFalse);
    });
  });
}
