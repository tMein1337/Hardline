// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/read_receipts.dart';
import 'package:hardline/features/chat/widgets/read_marks.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 13, 20);

  group('placeReadMarks', () {
    // Newest first, like Timeline.events. $r is a reaction and $j a join:
    // neither gets a message row.
    final events = <ReceiptSlot>[
      (eventId: r'$r', rowKey: null),
      (eventId: r'$3', rowKey: r'$3'),
      (eventId: r'$j', rowKey: null),
      (eventId: r'$2', rowKey: r'$2'),
      (eventId: r'$1', rowKey: r'$1'),
    ];

    test('a receipt on a message lands on that message', () {
      final placed = placeReadMarks(
        events: events,
        receipts: {'@bob:x': (eventId: r'$2', time: t0)},
      );
      expect(placed, {
        r'$2': [ReadMark(userId: '@bob:x', time: t0)],
      });
    });

    test('a receipt on a row-less event moves to the older message', () {
      final placed = placeReadMarks(
        events: events,
        receipts: {
          '@bob:x': (eventId: r'$r', time: t0),
          '@eve:x': (eventId: r'$j', time: t0),
        },
      );
      expect(placed.keys, unorderedEquals([r'$3', r'$2']));
      expect(placed[r'$3']!.single.userId, '@bob:x');
      expect(placed[r'$2']!.single.userId, '@eve:x');
    });

    test('a receipt for an event that is not loaded is left out', () {
      final placed = placeReadMarks(
        events: events,
        receipts: {'@bob:x': (eventId: r'$old', time: t0)},
      );
      expect(placed, isEmpty);
    });

    test('several on one row come newest first', () {
      final later = t0.add(const Duration(minutes: 5));
      final placed = placeReadMarks(
        events: events,
        receipts: {
          '@bob:x': (eventId: r'$1', time: t0),
          '@eve:x': (eventId: r'$1', time: later),
        },
      );
      expect(placed[r'$1']!.map((mark) => mark.userId), ['@eve:x', '@bob:x']);
    });

    test('a receipt below the oldest message row is dropped', () {
      final placed = placeReadMarks(
        events: [
          (eventId: r'$1', rowKey: r'$1'),
          (eventId: r'$j', rowKey: null),
        ],
        receipts: {'@bob:x': (eventId: r'$j', time: t0)},
      );
      expect(placed, isEmpty);
    });
  });

  group('othersReceipts', () {
    late FakeMatrixClient client;
    late Room room;

    setUp(() {
      client = FakeMatrixClient();
      room = client.addRoom('!a:example.org');
    });

    LatestReceiptStateData at(String eventId, int minutes) =>
        LatestReceiptStateData(
          eventId,
          t0.add(Duration(minutes: minutes)).millisecondsSinceEpoch,
        );

    test('leaves out our own receipt', () {
      room.receiptState = LatestReceiptState(
        global: LatestReceiptStateForTimeline(
          ownPrivate: null,
          ownPublic: at(r'$2', 0),
          latestOwnReceipt: at(r'$2', 0),
          otherUsers: {client.me: at(r'$2', 0), '@bob:x': at(r'$1', 0)},
        ),
      );
      expect(othersReceipts(room, [r'$2', r'$1']).keys, ['@bob:x']);
    });

    test('takes the newer of an unthreaded and a main-thread receipt', () {
      room.receiptState = LatestReceiptState(
        global: LatestReceiptStateForTimeline(
          ownPrivate: null,
          ownPublic: null,
          latestOwnReceipt: null,
          // Later timestamp, but further back in the room.
          otherUsers: {'@bob:x': at(r'$1', 9)},
        ),
        mainThread: LatestReceiptStateForTimeline(
          ownPrivate: null,
          ownPublic: null,
          latestOwnReceipt: null,
          otherUsers: {'@bob:x': at(r'$2', 0), '@eve:x': at(r'$1', 0)},
        ),
      );
      final receipts = othersReceipts(room, [r'$2', r'$1']);
      expect(receipts['@bob:x']!.eventId, r'$2');
      expect(receipts['@eve:x']!.eventId, r'$1');
    });

    test('falls back to the later timestamp when neither is loaded', () {
      room.receiptState = LatestReceiptState(
        global: LatestReceiptStateForTimeline(
          ownPrivate: null,
          ownPublic: null,
          latestOwnReceipt: null,
          otherUsers: {'@bob:x': at(r'$a', 9)},
        ),
        mainThread: LatestReceiptStateForTimeline(
          ownPrivate: null,
          ownPublic: null,
          latestOwnReceipt: null,
          otherUsers: {'@bob:x': at(r'$b', 0)},
        ),
      );
      expect(othersReceipts(room, const [])['@bob:x']!.eventId, r'$a');
    });
  });

  group('ReadMarks', () {
    Future<void> pump(WidgetTester tester, List<ReadMark> marks) async {
      final client = FakeMatrixClient();
      final room = client.addRoom('!a:example.org');
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body: Center(
                child: ReadMarks(room: room, marks: marks),
              ),
            ),
          ),
        ),
      );
    }

    List<ReadMark> people(int count) => [
      for (var i = 0; i < count; i++) ReadMark(userId: '@p$i:x', time: t0),
    ];

    testWidgets('shows three faces and counts the rest', (tester) async {
      await pump(tester, people(5));
      expect(find.text('+2'), findsOneWidget);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.message, startsWith('Read by\n'));
      expect('\n'.allMatches(tooltip.message!).length, 5);
    });

    testWidgets('no count when everybody has a face', (tester) async {
      await pump(tester, people(3));
      expect(find.textContaining('+'), findsNothing);
    });

    testWidgets('draws nothing without marks', (tester) async {
      await pump(tester, const []);
      expect(find.byType(Tooltip), findsNothing);
    });
  });

  group('ChatPrefsState.showReadReceipts', () {
    test('is on by default and survives a round trip', () {
      expect(const ChatPrefsState().showReadReceipts, isTrue);
      const off = ChatPrefsState(showReadReceipts: false);
      expect(ChatPrefsState.fromJson(off.toJson()), off);
    });

    test('older saved prefs without the key read as on', () {
      expect(
        ChatPrefsState.fromJson(const {'keepDrafts': false}).showReadReceipts,
        isTrue,
      );
    });
  });
}
