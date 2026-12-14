// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/highlight_provider.dart';
import 'package:hardline/features/chat/pinned_messages.dart';
import 'package:hardline/features/chat/widgets/message_actions.dart';
import 'package:hardline/features/chat/widgets/pinned_banner.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!a:example.org';

void main() {
  late FakeMatrixClient client;

  setUp(() {
    client = FakeMatrixClient();
  });

  void pin(List<String> ids) =>
      client.state(_room, EventTypes.RoomPinnedEvents, {'pinned': ids});

  Future<ProviderContainer> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  group('the list of pins', () {
    test('a new pin goes at the end, and only once', () {
      expect(withPin([r'$1'], r'$2'), [r'$1', r'$2']);
      expect(withPin([r'$1', r'$2'], r'$1'), [r'$1', r'$2']);
    });

    test('unpinning removes only that message', () {
      expect(withoutPin([r'$1', r'$2', r'$3'], r'$2'), [r'$1', r'$3']);
      expect(withoutPin([r'$1'], r'$9'), [r'$1']);
    });

    test('newest first is the reverse of the event', () {
      const pins = PinnedMessages(ids: [r'$1', r'$2'], canEdit: false);
      expect(pins.newestFirst, [r'$2', r'$1']);
    });

    test(
      'setPinned writes the state event, and nothing when unchanged',
      () async {
        final room = client.addRoom(_room, levels: {client.me: 50});
        pin([r'$1']);

        await setPinned(room, r'$2', pinned: true);
        expect(room.pinnedEventIds, [r'$1', r'$2']);
        expect(client.calls, ['state $_room m.room.pinned_events']);

        await setPinned(room, r'$2', pinned: true);
        expect(client.calls, hasLength(1));

        await setPinned(room, r'$1', pinned: false);
        expect(room.pinnedEventIds, [r'$2']);
      },
    );
  });

  group('the hover bar', () {
    Event message(Room room) => Event(
      content: {'msgtype': MessageTypes.Text, 'body': 'hello'},
      type: EventTypes.Message,
      eventId: r'$1',
      senderId: '@alice:example.org',
      originServerTs: DateTime(2026),
      room: room,
    );

    testWidgets('a moderator can pin and unpin', (tester) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      final event = message(room);
      await pump(tester, MessageActionBar(original: event, shown: event));

      await tester.tap(find.byKey(const Key('message_action_pin')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, [r'$1']);
      expect(find.byIcon(Icons.push_pin), findsOneWidget);

      await tester.tap(find.byKey(const Key('message_action_pin')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, isEmpty);
    });

    testWidgets('somebody who may not pin is not offered it', (tester) async {
      final room = client.addRoom(_room);
      final event = message(room);
      await pump(tester, MessageActionBar(original: event, shown: event));

      expect(find.byKey(const Key('message_action_pin')), findsNothing);
    });
  });

  group('the banner', () {
    testWidgets('is not there without pins', (tester) async {
      client.addRoom(_room);
      await pump(tester, const PinnedBanner(roomId: _room));
      expect(find.byKey(const Key('pinned_banner')), findsNothing);
    });

    testWidgets('walks the pins newest first and jumps to each', (
      tester,
    ) async {
      client.addRoom(_room);
      pin([r'$old', r'$new']);
      final container = await pump(tester, const PinnedBanner(roomId: _room));

      expect(find.text('Pinned message 1 of 2'), findsOneWidget);
      await tester.tap(find.byKey(const Key('pinned_banner_next')));
      await tester.pump();
      expect(container.read(highlightedEventProvider)?.eventId, r'$new');
      expect(find.text('Pinned message 2 of 2'), findsOneWidget);

      await tester.tap(find.byKey(const Key('pinned_banner_next')));
      await tester.pump();
      expect(container.read(highlightedEventProvider)?.eventId, r'$old');
      expect(find.text('Pinned message 1 of 2'), findsOneWidget);
    });

    testWidgets('can be switched off', (tester) async {
      client.addRoom(_room);
      pin([r'$1']);
      final container = await pump(tester, const PinnedBanner(roomId: _room));
      expect(find.text('Pinned message'), findsOneWidget);

      await container.read(chatPrefsProvider.notifier).setPinnedBanner(false);
      await tester.pump();
      expect(find.byKey(const Key('pinned_banner')), findsNothing);
    });

    testWidgets('lists every pin, and a moderator can unpin from there', (
      tester,
    ) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2']);
      await pump(tester, const PinnedBanner(roomId: _room));

      await tester.tap(find.byKey(const Key('pinned_banner_list')));
      await tester.pumpAndSettle();
      expect(find.text('2 pinned messages'), findsOneWidget);

      await tester.tap(find.byKey(const Key(r'pinned_unpin_$1')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, [r'$2']);
      expect(find.text('1 pinned message'), findsOneWidget);
    });
  });
}
