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

  test('the event a receipt names decides, its own time only without it', () {
    bool covers(int sent, {DateTime? namedAt}) => receiptCovers(
      at(20),
      eventId: '\$$sent',
      time: time(sent),
      namedAt: namedAt,
    );
    expect(covers(10), isTrue);
    expect(covers(30), isFalse);
    expect(covers(10, namedAt: time(5)), isFalse);
    expect(covers(10, namedAt: time(10)), isTrue);
    expect(covers(20, namedAt: time(5)), isTrue, reason: 'named itself');
  });
}
