// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/highlight_provider.dart';
import 'package:hardline/features/chat/pinned_messages.dart';
import 'package:hardline/features/chat/widgets/message_actions.dart';
import 'package:hardline/features/chat/widgets/pinned_banner.dart';
import 'package:hardline/features/chat/widgets/pinned_list.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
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
        final container = ProviderContainer(
          overrides: [clientProvider.overrideWithValue(client)],
        );
        addTearDown(container.dispose);
        final sent = container.read(sentPinsProvider.notifier);

        await sent.setPinned(room, r'$2', pinned: true);
        expect(room.pinnedEventIds, [r'$1', r'$2']);
        expect(client.calls, ['state $_room m.room.pinned_events']);

        await sent.setPinned(room, r'$2', pinned: true);
        expect(client.calls, hasLength(1));

        await sent.setPinned(room, r'$1', pinned: false);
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

    testWidgets('has no list button: that is the header\'s pin button', (
      tester,
    ) async {
      client.addRoom(_room);
      pin([r'$1', r'$2']);
      await pump(tester, const PinnedBanner(roomId: _room));
      expect(find.byKey(const Key('pinned_banner')), findsOneWidget);
      expect(find.byIcon(Icons.list), findsNothing);
      expect(find.text('View all'), findsNothing);
    });

    testWidgets('the list shows every pin, and a moderator can unpin there', (
      tester,
    ) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2']);
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            key: const Key('open_pins'),
            onPressed: () => showPinnedMessages(context, _room),
            child: const Text('Pins'),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open_pins')));
      await tester.pumpAndSettle();
      expect(find.text('2 pinned messages'), findsOneWidget);

      await hover(tester, find.byKey(const Key(r'pinned_entry_$1')));
      await tester.tap(find.byKey(const Key(r'pinned_unpin_$1')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, [r'$2']);
      expect(find.text('1 pinned message'), findsOneWidget);
    });
  });

  group('the overview', () {
    Future<ProviderContainer> list(
      WidgetTester tester, {
      double height = 700,
    }) => pump(
      tester,
      SizedBox(
        width: 340,
        height: height,
        child: const PinnedMessagesList(roomId: _room),
      ),
    );

    testWidgets('shows the last pinned first and jumps on a click', (
      tester,
    ) async {
      client.addRoom(_room);
      pin([r'$old', r'$new']);
      final container = await list(tester);
      await tester.pumpAndSettle();

      final newY = tester
          .getTopLeft(find.byKey(const Key(r'pinned_entry_$new')))
          .dy;
      final oldY = tester
          .getTopLeft(find.byKey(const Key(r'pinned_entry_$old')))
          .dy;
      expect(newY, lessThan(oldY));

      await tester.tap(find.byKey(const Key(r'pinned_entry_$old')));
      await tester.pump();
      expect(container.read(highlightedEventProvider)?.eventId, r'$old');
    });

    testWidgets('unpinning can be taken back', (tester) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2', r'$3']);
      await list(tester);
      await tester.pumpAndSettle();

      await hover(tester, find.byKey(const Key(r'pinned_entry_$2')));
      await tester.tap(find.byKey(const Key(r'pinned_unpin_$2')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, [r'$1', r'$3']);
      expect(find.text('Unpinned for everyone'), findsOneWidget);

      await tester.tap(find.byKey(const Key('notice_action')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, [r'$1', r'$2', r'$3']);
      expect(find.byKey(const Key('notice')), findsNothing);
    });

    testWidgets('the undo offer goes away on its own', (tester) async {
      client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2']);
      await list(tester);
      await tester.pumpAndSettle();

      await hover(tester, find.byKey(const Key(r'pinned_entry_$1')));
      await tester.tap(find.byKey(const Key(r'pinned_unpin_$1')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('notice')), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('notice')), findsNothing);
    });

    testWidgets('unpin all asks first', (tester) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2']);
      await list(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('pinned_list_more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pinned_unpin_all')));
      await tester.pumpAndSettle();
      expect(find.text('Unpin all 2 messages?'), findsOneWidget);
      expect(room.pinnedEventIds, hasLength(2));

      await tester.tap(find.byKey(const Key('pinned_confirm_unpin_all')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, isEmpty);
      expect(find.byKey(const Key('pinned_empty')), findsOneWidget);
      expect(find.text('All pins removed for everyone'), findsOneWidget);

      await tester.tap(find.byKey(const Key('notice_action')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, [r'$1', r'$2']);
    });

    testWidgets('a short side card keeps its questions in view', (
      tester,
    ) async {
      client.addRoom(_room, levels: {client.me: 50});
      pin([for (var i = 0; i < kPinnedSearchFrom; i++) '\$$i']);
      await pump(
        tester,
        const SizedBox(
          width: 340,
          height: 150,
          child: PinnedMessagesList(roomId: _room, shortBelow: 300),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pinned_list_more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pinned_unpin_all')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final confirm = find.byKey(const Key('pinned_confirm_unpin_all'));
      expect(confirm.hitTestable(), findsOneWidget);

      await tester.tap(confirm);
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.byKey(const Key('notice_action')).hitTestable(),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('a finger scrolls a short card to its last pin', (
      tester,
    ) async {
      client.addRoom(_room);
      pin([for (var i = 0; i < 8; i++) '\$$i']);
      await pump(
        tester,
        const SizedBox(
          width: 340,
          height: 150,
          child: PinnedMessagesList(roomId: _room, shortBelow: 300),
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.drag(
          find.byKey(const Key('pinned_list')),
          const Offset(0, -80),
        );
        await tester.pumpAndSettle();
      }
      final last = tester.getRect(find.byKey(const Key(r'pinned_entry_$0')));
      final list = tester.getRect(find.byKey(const Key('pinned_list')));
      expect(last.bottom, lessThanOrEqualTo(list.bottom));
    });

    testWidgets('the search keeps the keyboard as the list gets short', (
      tester,
    ) async {
      client.addRoom(_room);
      pin([for (var i = 0; i < 20; i++) '\$$i']);
      final height = ValueNotifier(600.0);
      addTearDown(height.dispose);
      await pump(
        tester,
        ValueListenableBuilder(
          valueListenable: height,
          builder: (context, value, child) =>
              SizedBox(width: 340, height: value, child: child),
          child: const PinnedMessagesList(roomId: _room, shortBelow: 300),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pinned_search')));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byKey(const Key('pinned_search')),
        matching: find.byType(EditableText),
      );
      for (final value in [250.0, 600.0]) {
        height.value = value;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
      }
    });

    testWidgets('unpinning leaves a short list where it is', (tester) async {
      client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2', r'$3']);
      await pump(
        tester,
        const SizedBox(
          width: 340,
          height: 150,
          child: PinnedMessagesList(roomId: _room, shortBelow: 300),
        ),
      );
      await tester.pumpAndSettle();
      final last = find.byKey(const Key(r'pinned_entry_$3'));
      final before = tester.getTopLeft(last);
      await hover(tester, last);
      await tester.tap(find.byKey(const Key(r'pinned_unpin_$3')));
      await tester.pump(const Duration(milliseconds: 600));
      final next = find.byKey(const Key(r'pinned_entry_$2'));
      expect(tester.getTopLeft(next), before);
      expect(
        find.byKey(const Key('notice_action')).hitTestable(),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('without the right to pin, nothing can be unpinned', (
      tester,
    ) async {
      client.addRoom(_room);
      pin([r'$1', r'$2']);
      await list(tester);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pinned_read_only')), findsOneWidget);
      expect(find.byKey(const Key('pinned_list_more')), findsNothing);
      await hover(tester, find.byKey(const Key(r'pinned_entry_$1')));
      expect(find.byKey(const Key(r'pinned_jump_$1')), findsOneWidget);
      expect(find.byKey(const Key(r'pinned_unpin_$1')), findsNothing);
    });

    testWidgets('says so when nothing is pinned', (tester) async {
      client.addRoom(_room, levels: {client.me: 50});
      await list(tester);
      expect(find.byKey(const Key('pinned_empty')), findsOneWidget);
      expect(find.text('Nothing pinned yet'), findsOneWidget);
    });

    testWidgets('gets a search field from six pins on', (tester) async {
      client.addRoom(_room);
      pin([for (var i = 0; i < kPinnedSearchFrom; i++) '\$$i']);
      await list(tester);
      expect(find.byKey(const Key('pinned_search')), findsOneWidget);
    });

    testWidgets('has no search field below six pins', (tester) async {
      client.addRoom(_room);
      pin([for (var i = 0; i < kPinnedSearchFrom - 1; i++) '\$$i']);
      await list(tester);
      expect(find.byKey(const Key('pinned_search')), findsNothing);
    });

    test('the side card opens on the pinned tab', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);

      await openPinnedTab(container);
      expect(container.read(shellPrefsProvider).sideTab, SideTab.pinned);
      expect(container.read(sideCardShownProvider), isTrue);

      // Putting them away goes back to where the card was: closed.
      await closePinnedTab(container);
      expect(container.read(shellPrefsProvider).sideTab, SideTab.members);
      expect(container.read(sideCardShownProvider), isFalse);
    });

    test(
      'putting the pins away does not move them to the second card',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);
        final shell = container.read(shellPrefsProvider.notifier);
        await shell.setSideCard(open: true);
        await shell.showTab(SideTab.threads);
        await shell.showTab(SideTab.members, second: true);

        await openPinnedTab(container);
        await closePinnedTab(container);
        final now = container.read(shellPrefsProvider);
        expect(now.sideTab, SideTab.threads);
        expect(now.secondTab, SideTab.members);
        expect(container.read(sideCardShownProvider), isTrue);
      },
    );

    testWidgets('the keyboard reaches an entry and its actions', (
      tester,
    ) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1']);
      await list(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key(r'pinned_unpin_$1')), findsNothing);

      // The ⋯ menu, then the entry itself.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.byKey(const Key(r'pinned_unpin_$1')), findsOneWidget);

      // On to Jump, then Unpin, and the bar stays while focus is inside.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.byKey(const Key(r'pinned_unpin_$1')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, isEmpty);
    });

    test('a tab picked by hand makes the way back its own', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      final shell = container.read(shellPrefsProvider.notifier);

      // Opened from a closed card, then left and come back to by hand.
      await openPinnedTab(container);
      await shell.showTab(SideTab.threads);
      await shell.showTab(SideTab.pinned);

      await closePinnedTab(container);
      expect(container.read(shellPrefsProvider).sideTab, isNot(SideTab.pinned));
      expect(container.read(sideCardShownProvider), isTrue);
    });

    testWidgets('one undo takes back several unpins in a row', (tester) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2', r'$3']);
      await list(tester);
      await tester.pumpAndSettle();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      for (final id in [r'$1', r'$2']) {
        await mouse.moveTo(
          tester.getCenter(find.byKey(Key('pinned_entry_$id'))),
        );
        await tester.pump();
        await tester.tap(find.byKey(Key('pinned_unpin_$id')));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(room.pinnedEventIds, [r'$3']);

      await tester.tap(find.byKey(const Key('notice_action')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(room.pinnedEventIds, [r'$1', r'$2', r'$3']);
    });

    testWidgets('unpins in a row build on what was sent, not on the sync', (
      tester,
    ) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2', r'$3']);
      await list(tester);
      await tester.pumpAndSettle();
      client.holdState = true;

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      Future<void> unpin(String id) async {
        await mouse.moveTo(
          tester.getCenter(find.byKey(Key('pinned_entry_$id'))),
        );
        await tester.pump();
        await tester.tap(find.byKey(Key('pinned_unpin_$id')));
        await tester.pump();
      }

      await unpin(r'$1');
      await unpin(r'$2');
      // The first send's sync comes in before the second's.
      client.heldState.removeAt(0)();
      await tester.pump();
      expect(find.byKey(const Key(r'pinned_entry_$2')), findsNothing);

      await unpin(r'$3');
      for (final sync in client.heldState) {
        sync();
      }
      client.heldState.clear();
      await tester.pump(const Duration(seconds: 11));
      expect(room.pinnedEventIds, isEmpty);
    });

    testWidgets('a pin from the timeline builds on an unpin not yet synced', (
      tester,
    ) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2']);
      final container = await list(tester);
      await tester.pumpAndSettle();
      client.holdState = true;

      await hover(tester, find.byKey(const Key(r'pinned_entry_$1')));
      await tester.tap(find.byKey(const Key(r'pinned_unpin_$1')));
      await tester.pump();
      // The message's own pin button, elsewhere, before the sync.
      await container
          .read(sentPinsProvider.notifier)
          .setPinned(room, r'$3', pinned: true);
      for (final sync in client.heldState) {
        sync();
      }
      client.heldState.clear();
      await tester.pump(const Duration(seconds: 11));
      expect(room.pinnedEventIds, [r'$2', r'$3']);
    });

    testWidgets('a failed undo offers itself again', (tester) async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$1', r'$2']);
      await list(tester);
      await tester.pumpAndSettle();

      await hover(tester, find.byKey(const Key(r'pinned_entry_$1')));
      await tester.tap(find.byKey(const Key(r'pinned_unpin_$1')));
      await tester.pump(const Duration(milliseconds: 300));
      client.refuse['state'] = FakeMatrixClient.forbidden();
      await tester.tap(find.byKey(const Key('notice_action')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('notice')), findsOneWidget);
      expect(room.pinnedEventIds, [r'$2']);

      client.refuse.remove('state');
      await tester.tap(find.byKey(const Key('notice_action')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(room.pinnedEventIds, [r'$1', r'$2']);
    });

    test('a pin taken back before its sync stays taken back', () async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$a']);
      final container = ProviderContainer(
        overrides: [clientProvider.overrideWithValue(client)],
      );
      addTearDown(container.dispose);
      final sent = container.read(sentPinsProvider.notifier);
      client.holdState = true;

      await sent.setPinned(room, r'$b', pinned: true);
      await sent.setPinned(room, r'$b', pinned: false);
      // The first sync comes, the second not yet.
      client.heldState.removeAt(0)();
      await pumpEventQueue();
      expect(sent.current(room), [r'$a']);

      await sent.setPinned(room, r'$c', pinned: true);
      for (final sync in client.heldState) {
        sync();
      }
      await pumpEventQueue();
      expect(room.pinnedEventIds, [r'$a', r'$c']);
      expect(sent.current(room), [r'$a', r'$c']);
    });

    test('somebody else\'s pin is kept under ours', () async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$a', r'$x']);
      final container = ProviderContainer(
        overrides: [clientProvider.overrideWithValue(client)],
      );
      addTearDown(container.dispose);
      final sent = container.read(sentPinsProvider.notifier);
      client.holdState = true;

      await sent.setPinned(room, r'$x', pinned: false);
      // Our change and another moderator's pin of $y after it arrive.
      client.heldState.removeAt(0)();
      await pumpEventQueue();
      pin([r'$a', r'$y']);
      expect(sent.current(room), [r'$a', r'$y']);

      await sent.setPinned(room, r'$z', pinned: true);
      client.heldState.removeAt(0)();
      expect(room.pinnedEventIds, [r'$a', r'$y', r'$z']);
    });

    test('a later change by somebody else ends our writes', () async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$a']);
      final container = ProviderContainer(
        overrides: [clientProvider.overrideWithValue(client)],
      );
      addTearDown(container.dispose);
      final sent = container.read(sentPinsProvider.notifier);
      client.holdState = true;

      await sent.setPinned(room, r'$x', pinned: true);
      // Our change and another moderator's after it come in one sync.
      client.heldState.removeAt(0)();
      client.stateEvent(
        room,
        MatrixEvent(
          type: EventTypes.RoomPinnedEvents,
          content: {
            'pinned': [r'$a'],
          },
          senderId: '@mod:example.org',
          stateKey: '',
          eventId: r'$theirs',
          originServerTs: DateTime.now(),
        ),
      );
      await pumpEventQueue();
      expect(sent.current(room), [r'$a']);

      await sent.setPinned(room, r'$y', pinned: true);
      client.heldState.removeAt(0)();
      expect(room.pinnedEventIds, [r'$a', r'$y']);
    });

    test('a change by somebody else before ours keeps ours on top', () async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$a']);
      final container = ProviderContainer(
        overrides: [clientProvider.overrideWithValue(client)],
      );
      addTearDown(container.dispose);
      final sent = container.read(sentPinsProvider.notifier);
      client.holdState = true;

      await sent.setPinned(room, r'$x', pinned: true);
      // Theirs, ordered before ours, comes after our answer.
      client.stateEvent(
        room,
        MatrixEvent(
          type: EventTypes.RoomPinnedEvents,
          content: {
            'pinned': [r'$a', r'$w'],
          },
          senderId: '@mod:example.org',
          stateKey: '',
          eventId: r'$theirs',
          originServerTs: DateTime.now(),
        ),
      );
      await pumpEventQueue();
      expect(sent.current(room), [r'$a', r'$w', r'$x']);
    });

    test('a limited sync asked for before our answer keeps ours', () async {
      final room = client.addRoom(_room, levels: {client.me: 50});
      pin([r'$a', r'$b']);
      final container = ProviderContainer(
        overrides: [clientProvider.overrideWithValue(client)],
      );
      addTearDown(container.dispose);
      final sent = container.read(sentPinsProvider.notifier);
      client.holdState = true;
      MatrixEvent theirs(String id) => MatrixEvent(
        type: EventTypes.RoomPinnedEvents,
        content: {
          'pinned': [r'$a', r'$b'],
        },
        senderId: '@mod:example.org',
        stateKey: '',
        eventId: id,
        originServerTs: DateTime.now(),
      );

      await sent.setPinned(room, r'$a', pinned: false);
      // A history page passed on as a sync of the SDK's own is no sync.
      client.onSync.add(SyncUpdate(nextBatch: ''));
      // Made before our write was stored: ours is still to come.
      client.stateEvent(room, theirs(r'$t1'), limited: true);
      await pumpEventQueue();
      expect(sent.current(room), [r'$b']);

      // Asked for after the answer, and without ours: ours was older.
      client.stateEvent(room, theirs(r'$t2'), limited: true);
      await pumpEventQueue();
      expect(sent.current(room), [r'$a', r'$b']);
    });

    test('pins taken from the second card go back there', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      final shell = container.read(shellPrefsProvider.notifier);
      await shell.setSideCard(open: true);
      await shell.showTab(SideTab.threads);
      await shell.showTab(SideTab.pinned, second: true);

      await openPinnedTab(container);
      await closePinnedTab(container);
      final now = container.read(shellPrefsProvider);
      expect(now.sideTab, SideTab.threads);
      expect(now.secondTab, SideTab.pinned);
    });

    test('opening the pins again keeps the way back', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(shellPrefsProvider.notifier)
          .showTab(SideTab.threads);

      await openPinnedTab(container);
      // The header's pin button while they are already open.
      await openPinnedTab(container);
      await closePinnedTab(container);
      expect(container.read(shellPrefsProvider).sideTab, SideTab.threads);
      expect(container.read(sideCardShownProvider), isFalse);
    });

    test('undo puts back only what it took away', () {
      expect(
        restoredPins(
          before: [r'$1', r'$2', r'$3'],
          removed: {r'$1'},
          // Somebody else unpinned $3 and pinned $4 meanwhile.
          now: [r'$2', r'$4'],
        ),
        [r'$1', r'$2', r'$4'],
      );
    });
  });
}

Future<void> hover(WidgetTester tester, Finder target) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: tester.getCenter(target));
  addTearDown(mouse.removePointer);
  await tester.pump();
}
