// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/own_receipts.dart';
import 'package:matrix/matrix.dart';

import '../../support/fake_matrix.dart';

const _room = '!room:example.org';
const _friend = '@friend:example.org';

void main() {
  late Room room;

  LatestReceiptStateData at(int ts) => LatestReceiptStateData('\$$ts', ts);

  setUp(() {
    final client = FakeMatrixClient()
      ..addRoom(_room, name: 'General', members: [_friend]);
    room = client.getRoomById(_room)!;
  });

  void lastMessage(int ts, {String? thread}) => room.lastEvent = Event(
    content: {
      'msgtype': 'm.text',
      'body': 'hi',
      if (thread != null)
        'm.relates_to': {'rel_type': 'm.thread', 'event_id': thread},
    },
    type: EventTypes.Message,
    eventId: r'$last',
    senderId: _friend,
    originServerTs: DateTime.fromMillisecondsSinceEpoch(ts),
    room: room,
  );

  test('never read', () {
    expect(ownReadAt(room), 0);
    lastMessage(10);
    expect(hasUnseenMessages(room), isTrue);
  });

  test('a newer public receipt beats an older private one', () {
    room.receiptState.global
      ..ownPrivate = at(5)
      ..ownPublic = at(20)
      ..latestOwnReceipt = at(5);
    expect(ownReadAt(room), 20);
    expect(ownReadAt(room, thread: r'$root'), 20);
  });

  test('a receipt for the main thread reads the main timeline only', () {
    room.receiptState.mainThread = LatestReceiptStateForTimeline.empty()
      ..ownPublic = at(20);
    lastMessage(10);
    expect(room.hasNewMessages, isTrue, reason: 'the SDK overlooks it');
    expect(hasUnseenMessages(room), isFalse);

    lastMessage(10, thread: r'$root');
    expect(hasUnseenMessages(room), isTrue);
    lastMessage(30);
    expect(hasUnseenMessages(room), isTrue);
  });
}
