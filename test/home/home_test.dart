// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/storage/account_values.dart';
import 'package:hardline/features/chat/highlight_provider.dart';
import 'package:hardline/features/common/unread_badge.dart';
import 'package:hardline/features/home/for_you.dart';
import 'package:hardline/features/home/home_prefs.dart';
import 'package:hardline/features/home/home_view.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _me = '@me:example.org';
const _friend = '@friend:example.org';
const _room = '!room:example.org';

void main() {
  late FakeMatrixClient client;
  late MemoryAccountValues stored;

  setUp(() {
    stored = MemoryAccountValues();
    client = FakeMatrixClient();
    client.addRoom(_room, name: 'General', members: [_friend]);
  });

  Future<ProviderContainer> container([
    Map<String, Object> values = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
        accountValuesProvider.overrideWithValue(stored),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('HomeLayout', () {
    test('moves, hides, adds back and resets', () async {
      final c = await container();
      final prefs = c.read(homeLayoutProvider.notifier);
      expect(c.read(homeLayoutProvider.notifier).isStandard, isTrue);

      prefs.move(1, 3);
      expect(c.read(homeLayoutProvider).visible.take(4), [
        HomeCard.requests,
        HomeCard.forYou,
        HomeCard.invites,
        HomeCard.live,
      ]);

      prefs.hide(HomeCard.invites);
      expect(
        c.read(homeLayoutProvider).visible,
        isNot(contains(HomeCard.invites)),
      );

      prefs.add(HomeCard.invites);
      expect(c.read(homeLayoutProvider).visible.last, HomeCard.invites);

      prefs.reset();
      expect(c.read(homeLayoutProvider.notifier).isStandard, isTrue);
    });

    test('survives a restart and adds cards it did not know', () async {
      final c = await container({
        'home_cards_v1': '{"order":["unread","live"],"hidden":["live"]}',
      });
      final layout = c.read(homeLayoutProvider);
      // Requests to join go first, the other new ones last.
      expect(layout.order.take(3), [
        HomeCard.requests,
        HomeCard.unread,
        HomeCard.live,
      ]);
      expect(layout.hidden, {HomeCard.live});
      expect(layout.order.toSet(), homeCards.toSet());
    });
  });

  group('classifyForYou', () {
    Event event(
      Map<String, Object?> content, {
      String type = 'm.room.message',
      String sender = _friend,
    }) => Event(
      content: content,
      type: type,
      eventId: '\$${content.hashCode}',
      senderId: sender,
      originServerTs: DateTime(2026, 12, 12, 14),
      room: client.getRoomById(_room)!,
    );

    Event mine() =>
        event({'body': 'my message', 'msgtype': 'm.text'}, sender: _me);

    Future<Event?> lookup(String _) async => mine();

    test('a reply to my message', () async {
      final found = await classifyForYou(
        event({
          'msgtype': 'm.text',
          'body': '> <@me:example.org> my message\n\nsounds good',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': r'$mine'},
          },
        }),
        _me,
        lookup,
      );
      expect(found?.kind, ForYouKind.reply);
      expect(found?.text, 'sounds good');
    });

    test('a mention', () async {
      final found = await classifyForYou(
        event({
          'msgtype': 'm.text',
          'body': 'hey me',
          'm.mentions': {
            'user_ids': [_me],
          },
        }),
        _me,
        (_) async => null,
      );
      expect(found?.kind, ForYouKind.mention);
      expect(found?.thread, 'main');
    });

    test('a reaction to my message', () async {
      final found = await classifyForYou(
        event({
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': r'$mine',
            'key': '👍',
          },
        }, type: 'm.reaction'),
        _me,
        lookup,
      );
      expect(found?.kind, ForYouKind.reaction);
      expect(found?.text, 'my message');
      expect(found?.reaction, '👍');
      expect(found?.target, r'$mine');
    });

    test('knows the thread, of a reaction from the message it is on', () async {
      const inThread = {
        'rel_type': 'm.thread',
        'event_id': r'$root',
        'is_falling_back': true,
        'm.in_reply_to': {'event_id': r'$mine'},
      };
      final reply = await classifyForYou(
        event({'msgtype': 'm.text', 'body': 'yes', 'm.relates_to': inThread}),
        _me,
        lookup,
      );
      expect(reply?.thread, r'$root');
      expect(ForYouEntry.fromJson(reply!.toJson()).thread, r'$root');

      final reaction = await classifyForYou(
        event({
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': r'$mine',
            'key': '👍',
          },
        }, type: 'm.reaction'),
        _me,
        (_) async => event({
          'msgtype': 'm.text',
          'body': 'my message',
          'm.relates_to': inThread,
        }, sender: _me),
      );
      expect(reaction?.thread, r'$root');
    });

    test('nothing for my own messages or other people\'s', () async {
      expect(await classifyForYou(mine(), _me, lookup), isNull);
      expect(
        await classifyForYou(
          event({'msgtype': 'm.text', 'body': 'hello all'}),
          _me,
          (_) async => null,
        ),
        isNull,
      );
    });
  });

  group('ForYouLog', () {
    ForYouEntry entry(String id, int minute) => ForYouEntry(
      eventId: id,
      roomId: _room,
      senderId: _friend,
      kind: ForYouKind.mention,
      text: id,
      time: DateTime(2026, 12, 12, 14, minute),
    );

    test('keeps entries newest first and remembers what was read', () async {
      final c = await container();
      final log = c.read(forYouProvider.notifier)
        ..record(entry('a', 1))
        ..record(entry('b', 2))
        ..record(entry('a', 1));
      expect(c.read(forYouProvider).entries.map((e) => e.eventId), ['b', 'a']);
      expect(c.read(forYouProvider).unread, 2);

      log.markRead(entry('b', 2));
      expect(c.read(forYouProvider).unread, 1);
      log.markAllRead();
      expect(c.read(forYouProvider).unread, 0);

      // A second container reads the same account database back.
      await log.ready;
      await pumpEventQueue();
      final prefs = c.read(prefsProvider);
      final again = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          accountValuesProvider.overrideWithValue(stored),
        ],
      );
      addTearDown(again.dispose);
      again.read(forYouProvider);
      await again.read(forYouProvider.notifier).ready;
      expect(again.read(forYouProvider).entries, hasLength(2));
      expect(again.read(forYouProvider).unread, 0);
    });

    test('forgets what was deleted, and reactions on it', () async {
      final c = await container();
      c.read(forYouProvider.notifier)
        ..record(entry('a', 1))
        ..record(
          ForYouEntry(
            eventId: 'r',
            roomId: _room,
            senderId: _friend,
            kind: ForYouKind.reaction,
            text: 'my deleted message',
            time: DateTime(2026, 12, 12, 14, 2),
            reaction: '👍',
            target: 'mine',
          ),
        )
        ..record(entry('b', 3))
        ..forget('a')
        ..forget('mine');
      expect(c.read(forYouProvider).entries.map((e) => e.eventId), ['b']);
    });

    test('looking at a room reads what came from it', () async {
      final c = await container();
      final log = c.read(forYouProvider.notifier)
        ..record(entry('a', 1))
        ..record(
          ForYouEntry(
            eventId: 'elsewhere',
            roomId: '!other:example.org',
            senderId: _friend,
            kind: ForYouKind.reaction,
            text: 'x',
            time: DateTime(2026, 12, 12, 14, 3),
            reaction: '👍',
          ),
        );
      log.markRoomRead(_room);
      final state = c.read(forYouProvider);
      expect(state.unread, 1);
      expect(
        state.isRead(state.entries.firstWhere((e) => e.eventId == 'a')),
        isTrue,
      );
    });

    test('what arrives while its room is on screen is read at once', () async {
      final c = await container();
      final inView = c.read(roomsInViewProvider);
      final viewer = Object();
      inView.set(_room, viewer, looking: true);
      final log = c.read(forYouProvider.notifier)..record(entry('a', 1));
      expect(c.read(forYouProvider).unread, 0);

      inView.set(_room, viewer, looking: false);
      log.record(entry('b', 2));
      expect(c.read(forYouProvider).unread, 1);
      expect(c.read(forYouProvider).isRead(entry('a', 1)), isTrue);
    });

    group('read on another device', () {
      LatestReceiptStateForTimeline readAt(int minute) =>
          LatestReceiptStateForTimeline.empty()
            ..ownPublic = LatestReceiptStateData(
              r'$read',
              DateTime(2026, 12, 12, 14, minute).millisecondsSinceEpoch,
            );
      LatestReceiptState receipts({
        LatestReceiptStateForTimeline? main,
        Map<String, LatestReceiptStateForTimeline> threads = const {},
      }) => LatestReceiptState(
        global: LatestReceiptStateForTimeline.empty(),
        mainThread: main,
        byThread: threads,
      );
      ForYouEntry threaded(String id, int minute) => ForYouEntry(
        eventId: id,
        roomId: _room,
        senderId: _friend,
        kind: ForYouKind.reply,
        text: id,
        time: DateTime(2026, 12, 12, 14, minute),
        thread: r'$root',
      );
      ForYouEntry main(String id, int minute) => ForYouEntry(
        eventId: id,
        roomId: _room,
        senderId: _friend,
        kind: ForYouKind.mention,
        text: id,
        time: DateTime(2026, 12, 12, 14, minute),
        thread: 'main',
      );
      Event message(String id, int minute, {String? thread}) => Event(
        content: {
          'msgtype': 'm.text',
          'body': 'hey me',
          'm.mentions': {
            'user_ids': [_me],
          },
          if (thread != null)
            'm.relates_to': {'rel_type': 'm.thread', 'event_id': thread},
        },
        type: EventTypes.Message,
        eventId: id,
        senderId: _friend,
        originServerTs: DateTime(2026, 12, 12, 14, minute),
        room: client.getRoomById(_room)!,
      );
      setUp(() => client.storedEvent(message(r'$read', 2)));
      List<String> unread(ProviderContainer c) {
        final state = c.read(forYouProvider);
        return [
          for (final e in state.entries)
            if (!state.isRead(e)) e.eventId,
        ];
      }

      test('in the main timeline, by a client that knows threads', () async {
        final c = await container();
        final log = c.read(forYouProvider.notifier);
        await log.ready;
        log
          ..record(main('before', 1))
          ..record(threaded('thread', 1))
          ..record(main('after', 3));
        client.getRoomById(_room)!.receiptState = receipts(main: readAt(2));
        client.synced();
        await pumpEventQueue();
        expect(unread(c), ['after', 'thread']);
      });

      test('in a thread', () async {
        final c = await container();
        final log = c.read(forYouProvider.notifier);
        await log.ready;
        log
          ..record(main('main', 1))
          ..record(threaded('thread', 1));
        client.getRoomById(_room)!.receiptState = receipts(
          threads: {r'$root': readAt(2)},
        );
        client.synced();
        await pumpEventQueue();
        expect(unread(c), ['main']);
      });

      test('before the entry was recorded', () async {
        final c = await container();
        await c.read(forYouProvider.notifier).ready;
        client.getRoomById(_room)!.receiptState = receipts(main: readAt(2));
        client.onTimelineEvent
          ..add(message('before', 1))
          ..add(message('after', 3));
        await pumpEventQueue();
        expect(c.read(forYouProvider).entries, hasLength(2));
        expect(unread(c), ['after']);
      });

      test('scrolled up, before the entry', () async {
        final c = await container();
        final log = c.read(forYouProvider.notifier);
        await log.ready;
        log
          ..record(main('early', 1))
          ..record(main('late', 5));
        client.storedEvent(message(r'$read', 3));
        client.getRoomById(_room)!.receiptState = receipts(main: readAt(9));
        client.synced();
        await pumpEventQueue();
        expect(unread(c), ['late']);
      });

      test('in the order of the timeline, not of the clocks', () async {
        final c = await container();
        final log = c.read(forYouProvider.notifier);
        await log.ready;
        log
          ..record(main('fastClock', 5))
          ..record(main('late', 1));
        client
          ..storedEvent(message(r'$read', 2))
          ..storedOrder(['late', r'$read', 'fastClock']);
        client.getRoomById(_room)!.receiptState = receipts(main: readAt(3));
        client.synced();
        await pumpEventQueue();
        expect(unread(c), ['late']);
      });

      test('with entries that do not know their thread', () async {
        final c = await container();
        final log = c.read(forYouProvider.notifier);
        await log.ready;
        log
          ..record(entry('gone', 1))
          ..record(entry('inMain', 1))
          ..record(entry('inThread', 1));
        client
          ..storedEvent(message('inMain', 1))
          ..storedEvent(message('inThread', 1, thread: r'$root'));
        client.getRoomById(_room)!.receiptState = receipts(main: readAt(2));
        client.synced();
        await pumpEventQueue();
        expect(unread(c), unorderedEquals(['gone', 'inThread']));
      });

      test('while Hardline was closed', () async {
        final first = await container();
        await first.read(forYouProvider.notifier).ready;
        first.read(forYouProvider.notifier).record(main('a', 1));
        await pumpEventQueue();
        expect(unread(first), ['a']);

        client.getRoomById(_room)!.receiptState = receipts(main: readAt(2));
        final second = await container();
        await second.read(forYouProvider.notifier).ready;
        expect(second.read(forYouProvider).entries, hasLength(1));
        expect(unread(second), isEmpty);
      });
    });

    test('a reply found after switching accounts goes nowhere', () async {
      final other = FakeMatrixClient(me: '@other:example.org')
        ..addRoom(_room, name: 'General', members: [_friend]);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final current = NotifierProvider<_Current, Client>(
        () => _Current(client),
      );
      final c = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWith((ref) => ref.watch(current)),
          accountValuesProvider.overrideWithValue(stored),
        ],
      );
      addTearDown(c.dispose);
      await c.read(forYouProvider.notifier).ready;

      final room = client.getRoomById(_room)!;
      final lookup = Completer<void>();
      client
        ..holdEvents(() => lookup.future)
        ..storedEvent(
          Event(
            content: {'msgtype': 'm.text', 'body': 'mine'},
            type: EventTypes.Message,
            eventId: r'$mine',
            senderId: _me,
            originServerTs: DateTime(2026, 12, 12, 14),
            room: room,
          ),
        )
        ..onTimelineEvent.add(
          Event(
            content: {
              'msgtype': 'm.text',
              'body': 'secret',
              'm.relates_to': {
                'm.in_reply_to': {'event_id': r'$mine'},
              },
            },
            type: EventTypes.Message,
            eventId: r'$reply',
            senderId: _friend,
            originServerTs: DateTime(2026, 12, 12, 14, 1),
            room: room,
          ),
        );
      await pumpEventQueue();
      c.read(current.notifier).change(other);
      c.read(forYouProvider);
      lookup.complete();
      await pumpEventQueue();
      expect(c.read(forYouProvider).entries, isEmpty);
    });

    test('keeps nothing in the preference store', () async {
      final c = await container();
      c.read(forYouProvider.notifier).record(entry('a', 1));
      await c.read(forYouProvider.notifier).ready;
      c.read(forYouProvider.notifier).record(entry('b', 2));
      await pumpEventQueue();
      expect(
        c.read(prefsProvider).getKeys(),
        isNot(contains('home_for_you_v1')),
      );
      expect(stored.values['home_for_you_v1'], contains('"b"'));
    });

    test('takes over the old shared list for its own rooms only', () async {
      String json(String id, String room) =>
          '{"event":"$id","room":"$room","sender":"$_friend",'
          '"kind":"mention","text":"$id","ts":1}';
      final c = await container({
        'home_for_you_v1':
            '{"entries":[${json('mine', _room)},'
            '${json('theirs', '!elsewhere:example.org')}],"read":["mine"]}',
      });
      c.read(forYouProvider);
      await c.read(forYouProvider.notifier).ready;
      final state = c.read(forYouProvider);
      expect(state.entries.map((e) => e.eventId), ['mine']);
      expect(state.unread, 0);
      expect(c.read(prefsProvider).containsKey('home_for_you_v1'), isFalse);
    });
  });

  group('HomeView', () {
    Future<ProviderContainer> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
          ],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: const Scaffold(body: HomeView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(HomeView)));
    }

    testWidgets('greets and shows every card with its chip', (tester) async {
      await pump(tester);
      expect(
        find.textContaining(RegExp('^Good (morning|afternoon|evening), ')),
        findsOneWidget,
      );
      for (final card in homeCards) {
        if (card == HomeCard.requests) continue; // Nobody is asking.
        expect(find.byKey(Key('home_card_${card.name}')), findsOneWidget);
        expect(find.byKey(Key('home_chip_${card.name}')), findsOneWidget);
      }
      expect(find.text('All caught up.'), findsOneWidget);
      expect(find.text('No open invites.'), findsOneWidget);
    });

    testWidgets('lists a room only marked unread, with a dot', (tester) async {
      await client.getRoomById(_room)!.markUnread(true);
      await pump(tester);
      final row = find.byKey(const Key('home_unread_$kOtherRoomsId'));
      expect(
        find.descendant(of: row, matching: find.text('General')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.byType(MarkedUnreadDot)),
        findsOneWidget,
      );
      expect(find.text('1 unread'), findsOneWidget);
    });

    testWidgets('a group with unread messages keeps its number', (
      tester,
    ) async {
      await client.getRoomById(_room)!.markUnread(true);
      client.addRoom('!busy:example.org', name: 'Zebra').notificationCount = 3;
      final c = await pump(tester);
      final row = find.byKey(const Key('home_unread_$kOtherRoomsId'));
      expect(
        find.descendant(of: row, matching: find.text('3')),
        findsOneWidget,
      );
      expect(find.byType(MarkedUnreadDot), findsNothing);
      // The marked room counts as one on top.
      expect(find.text('4 unread'), findsOneWidget);

      // A click opens the messages the number is about.
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(
        c.read(selectedRoomIdsProvider)[kOtherRoomsId],
        '!busy:example.org',
      );
    });

    testWidgets('lists what is for you and marks it read', (tester) async {
      final c = await pump(tester);
      c
          .read(forYouProvider.notifier)
          .record(
            ForYouEntry(
              eventId: r'$hi',
              roomId: _room,
              senderId: _friend,
              kind: ForYouKind.reply,
              text: 'sounds good',
              time: DateTime.now(),
            ),
          );
      await tester.pumpAndSettle();
      expect(find.text('sounds good'), findsOneWidget);
      expect(find.text('1 for you'), findsOneWidget);

      await tester.tap(find.byKey(const Key('home_mark_all_read')));
      await tester.pumpAndSettle();
      expect(find.text('All caught up'), findsOneWidget);
      // Read entries leave the list instead of staying greyed out.
      expect(find.text('sounds good'), findsNothing);
      expect(find.text('All caught up.'), findsOneWidget);
    });

    testWidgets('a click opens the message in its room', (tester) async {
      client.addRoom(_room, name: 'General');
      final c = await pump(tester);
      final entry = ForYouEntry(
        eventId: r'$hi',
        roomId: _room,
        senderId: _friend,
        kind: ForYouKind.reply,
        text: 'sounds good',
        time: DateTime.now(),
      );
      c.read(forYouProvider.notifier).record(entry);
      await tester.pumpAndSettle();

      await tester.tap(find.text('sounds good'));
      await tester.pumpAndSettle();
      final jump = c.read(highlightedEventProvider);
      expect(jump?.roomId, _room);
      expect(jump?.eventId, r'$hi');
      // Visited: read, and gone from the list, with no menu in between.
      expect(c.read(forYouProvider).isRead(entry), isTrue);
      expect(find.text('Reply directly'), findsNothing);
      expect(find.text('sounds good'), findsNothing);
    });

    testWidgets(
      'a right-click offers "Reply directly", which answers in place',
      (tester) async {
        client.addRoom(_room, name: 'General');
        client.roomEvents[r'$hi'] = MatrixEvent(
          type: EventTypes.Message,
          content: {'msgtype': 'm.text', 'body': 'sounds good'},
          senderId: _friend,
          eventId: r'$hi',
          originServerTs: DateTime.now(),
        );
        final c = await pump(tester);
        final entry = ForYouEntry(
          eventId: r'$hi',
          roomId: _room,
          senderId: _friend,
          kind: ForYouKind.reply,
          text: 'sounds good',
          time: DateTime.now(),
        );
        c.read(forYouProvider.notifier).record(entry);
        await tester.pumpAndSettle();

        // A right-click opens the menu; the entry stays unread and on the list.
        await tester.tap(find.text('sounds good'), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.text('Reply directly'), findsOneWidget);
        expect(find.text('Open in General'), findsOneWidget);
        expect(find.text('Mark as read'), findsOneWidget);
        expect(c.read(forYouProvider).isRead(entry), isFalse);

        await tester.tap(find.text('Reply directly'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key(r'home_for_you_reply_field_$hi')),
          'see you there',
        );
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await tester.pumpAndSettle();

        final sent = client.sentMessages.single;
        expect(sent.roomId, _room);
        // After the SDK's quote of the message it answers.
        expect(sent.content['body'], endsWith('see you there'));
        final relates = sent.content['m.relates_to'] as Map<String, Object?>;
        expect(relates['m.in_reply_to'], {'event_id': r'$hi'});
        expect(
          (sent.content['m.mentions'] as Map<String, Object?>)['user_ids'],
          [_friend],
        );
        // Answered: read, and gone from the list.
        expect(c.read(forYouProvider).isRead(entry), isTrue);
        expect(find.text('sounds good'), findsNothing);
      },
    );

    testWidgets('a click on a row being answered closes the reply field', (
      tester,
    ) async {
      client.addRoom(_room, name: 'General');
      final c = await pump(tester);
      final entry = ForYouEntry(
        eventId: r'$hi',
        roomId: _room,
        senderId: _friend,
        kind: ForYouKind.reply,
        text: 'sounds good',
        time: DateTime.now(),
      );
      c.read(forYouProvider.notifier).record(entry);
      await tester.pumpAndSettle();

      await tester.tap(find.text('sounds good'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reply directly'));
      await tester.pumpAndSettle();
      final field = find.byKey(const Key(r'home_for_you_reply_field_$hi'));
      expect(field, findsOneWidget);
      // Ready to type: the field has the keyboard once the menu is gone.
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(find.text('Enter sends · Esc closes'), findsOneWidget);

      // Emoji are written as in the composer.
      await tester.enterText(field, ':tada');
      await tester.enterText(field, ':tada:');
      expect(tester.widget<TextField>(field).controller!.text, '🎉');

      // Not a visit: the draft is not thrown away by leaving Home.
      await tester.tap(find.text('sounds good'));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(c.read(highlightedEventProvider), isNull);
      expect(c.read(forYouProvider).isRead(entry), isFalse);
    });

    testWidgets('Customize hides a card and adds it back', (tester) async {
      final c = await pump(tester);
      await tester.tap(find.byKey(const Key('home_customize')));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);

      await tester.tap(find.byKey(const Key('home_hide_invites')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_card_invites')), findsNothing);
      expect(c.read(homeLayoutProvider).hidden, {HomeCard.invites});

      await tester.tap(find.byKey(const Key('home_add_card')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_gallery_add_invites')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_card_invites')), findsOneWidget);
      expect(c.read(homeLayoutProvider).visible.last, HomeCard.invites);

      await tester.tap(find.byKey(const Key('home_reset')));
      await tester.tap(find.byKey(const Key('home_customize')));
      await tester.pumpAndSettle();
      expect(c.read(homeLayoutProvider.notifier).isStandard, isTrue);
      expect(find.text('Customize'), findsOneWidget);
    });

    test('greeting follows the clock', () {
      expect(greetingFor(DateTime(2026, 1, 1, 8)), 'Good morning');
      expect(greetingFor(DateTime(2026, 1, 1, 13)), 'Good afternoon');
      expect(greetingFor(DateTime(2026, 1, 1, 22)), 'Good evening');
      expect(greetingFor(DateTime(2026, 1, 1, 2)), 'Good evening');
    });
  });

  group('space overview', () {
    const space = '!space:example.org';
    const far = '!far:example.org';
    const elsewhere = '!else:example.org';

    Future<ProviderContainer> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      client.addRoom(space, name: 'Crew', space: true);
      client.child(space, _room);
      client.addRoom(elsewhere, name: 'Elsewhere');
      client.hierarchyPages[space] = [
        [
          FakeMatrixClient.summary(_room, name: 'General', members: 2),
          FakeMatrixClient.summary(far, name: 'Far away', members: 9),
        ],
      ];
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
          ],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: const Scaffold(body: HomeView(spaceId: space)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(HomeView)));
    }

    ForYouEntry entry(String id, String roomId, String text) => ForYouEntry(
      eventId: id,
      roomId: roomId,
      senderId: _friend,
      kind: ForYouKind.reply,
      text: text,
      time: DateTime.now(),
    );

    testWidgets('opens with the space and lists its rooms with Join', (
      tester,
    ) async {
      await pump(tester);
      expect(find.byKey(const Key('space_overview')), findsOneWidget);
      expect(find.text('Crew'), findsOneWidget);
      expect(find.text('2 rooms · 1 member'), findsOneWidget);
      for (final card in spaceCards) {
        if (card == HomeCard.requests) continue; // Nobody is asking.
        expect(find.byKey(Key('home_card_${card.name}')), findsOneWidget);
      }
      // Invites have nothing to do with one space.
      expect(find.byKey(const Key('home_card_invites')), findsNothing);
      expect(find.byKey(const Key('space_join_$far')), findsOneWidget);
      expect(find.byKey(const Key('space_join_$_room')), findsNothing);
      expect(find.text('2 rooms'), findsOneWidget);
      expect([
        for (final card in spaceCards) card.inSpace,
      ], everyElement(isTrue));
    });

    testWidgets('lists a room only marked unread, with a dot', (tester) async {
      await client.getRoomById(_room)!.markUnread(true);
      await pump(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('home_unread_$_room')),
          matching: find.byType(MarkedUnreadDot),
        ),
        findsOneWidget,
      );
      expect(find.text('1 unread'), findsOneWidget);
    });

    testWidgets('shows only what is for you from the space', (tester) async {
      final c = await pump(tester);
      c.read(forYouProvider.notifier)
        ..record(entry(r'$in', _room, 'from the crew'))
        ..record(entry(r'$out', elsewhere, 'from elsewhere'));
      await tester.pumpAndSettle();
      expect(find.text('from the crew'), findsOneWidget);
      expect(find.text('from elsewhere'), findsNothing);
      expect(find.text('1 for you'), findsOneWidget);

      await tester.tap(find.byKey(const Key('home_mark_all_read')));
      await tester.pumpAndSettle();
      // Only the space's own is read; Home still has the other.
      expect(c.read(forYouProvider).unread, 1);
      expect(find.text('All caught up'), findsOneWidget);
    });

    testWidgets('keeps its own cards, apart from Home', (tester) async {
      final c = await pump(tester);
      await tester.tap(find.byKey(const Key('home_customize')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_hide_rooms')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_card_rooms')), findsNothing);
      expect(c.read(spaceLayoutProvider).hidden, {HomeCard.rooms});
      expect(c.read(homeLayoutProvider).hidden, isEmpty);
    });
  });
}

/// The account in use, which a test can change.
class _Current extends Notifier<Client> {
  _Current(this._first);

  final Client _first;

  @override
  Client build() => _first;

  void change(Client client) => state = client;
}
