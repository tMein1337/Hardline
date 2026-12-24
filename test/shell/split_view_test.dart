// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/features/chat/mentions.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/timeline_provider.dart';
import 'package:hardline/features/chat/widgets/chat_header.dart';
import 'package:hardline/features/rooms/room_list_provider.dart';
import 'package:hardline/features/shell/chat_windows.dart';
import 'package:hardline/features/shell/floating/floating_shell.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/shell/floating/side_card.dart';
import 'package:hardline/features/shell/pane_drag.dart';
import 'package:hardline/features/shell/room_navigation.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/shell/split_chat_area.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _a = '!a:example.org';
const _b = '!b:example.org';
const _c = '!c:example.org';
const _dm = '!dm:example.org';

/// Sends take until this completes, when set.
Completer<void>? sendGate;

class _Timeline extends TimelineController {
  _Timeline({required super.client, required super.roomId});

  @override
  Future<void> send(
    String text, {
    List<MentionCandidate> candidates = const [],
    Event? inReplyTo,
    String? threadRootId,
  }) async => sendGate?.future;
}

void main() {
  late FakeMatrixClient client;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_a, name: 'Alpha');
    client.addRoom(_b, name: 'Bravo');
    client.addRoom(_c, name: 'Charlie');
  });

  testWidgets('a direct chat keeps its name in the narrowest pane', (
    tester,
  ) async {
    client.addRoom(_dm, name: 'Dora');
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        '@dora:example.org': [_dm],
      },
    );
    client.state(_dm, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.state(_dm, EventTypes.RoomPinnedEvents, {
      'pinned': [r'$1'],
    });
    client.state(_dm, EventTypes.RoomPowerLevels, {
      'events': {kCallMemberEventType: 0},
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Future<void> pumpAt(double pane) => tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                // Less the card's margins.
                width: pane - 24,
                child: ChatHeader(
                  header: RoomHeader.from(client.getRoomById(_dm)!),
                  onSwap: () {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final openWindow = find.byKey(const Key('chat_header_open_window'));

    await pumpAt(kMinSplitPaneWidth);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('chat_header_pins')), findsOneWidget);
    expect(find.byKey(const Key('chat_header_call')), findsOneWidget);
    expect(openWindow, findsNothing);
    expect(tester.getSize(find.text('Dora')).width, greaterThan(20));

    final more = tester.element(find.byKey(const Key('chat_header_more')));
    await pumpAt(600);
    // A menu open from it survives the resize.
    expect(more.mounted, isTrue);
    expect(tester.takeException(), isNull);
    expect(openWindow, chatWindowsSupported ? findsOneWidget : findsNothing);
  });

  group('SplitView', () {
    Future<ProviderContainer> container() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(c.dispose);
      c.read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
      c
          .read(selectedRoomIdsProvider.notifier)
          .select(spaceId: kOtherRoomsId, roomId: _a);
      return c;
    }

    test('opens a second room beside the first and focuses it', () async {
      final c = await container();
      c.read(splitViewProvider.notifier).openBeside(_b);
      expect(c.read(splitViewProvider).roomId, _b);
      expect(c.read(activeRoomIdProvider), _b);
      expect(c.read(visibleRoomIdsProvider), {_a, _b});
    });

    test('the room the first pane shows moves over', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier);
      split.openBeside(_a);
      expect(c.read(splitViewProvider).roomId, _a);
      expect(c.read(selectedRoomIdProvider), isNull);

      // With a chat there already, the two trade places.
      split.openFromList(spaceId: kOtherRoomsId, roomId: _b);
      split.openBeside(_b);
      expect(c.read(splitViewProvider).roomId, _b);
      expect(c.read(selectedRoomIdProvider), _a);
    });

    test('the second pane keeps its room when the space changes', () async {
      final c = await container();
      c.read(splitViewProvider.notifier).openBeside(_b);
      c.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      expect(c.read(selectedRoomIdProvider), isNull);
      expect(c.read(splitViewProvider).roomId, _b);

      c
          .read(splitViewProvider.notifier)
          .openFromList(spaceId: kHomeSpaceId, roomId: _c);
      expect(c.read(selectedRoomIdProvider), _c);
      expect(c.read(splitViewProvider).roomId, _b);
    });

    test('going back to where its room was last open keeps it', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier);
      c.listen(splitViewProvider, (_, _) {});
      c.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      split.openBeside(_a);
      c.read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
      // At once: not for a frame is it in both.
      expect(c.read(selectedRoomIdProvider), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(splitViewProvider).roomId, _a);
      expect(c.read(selectedRoomIdProvider), isNull);
    });

    test('a link to its room only gives the second pane the focus', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier);
      split.openBeside(_b);
      split.focus(second: false);
      openRoomIn(c, _b);
      expect(c.read(activeRoomIdProvider), _b);
      expect(c.read(selectedRoomIdProvider), _a);
    });

    test('a room opened from elsewhere gets the focus', () async {
      final c = await container();
      c.read(splitViewProvider.notifier).openBeside(_b);
      openRoomIn(c, _c);
      expect(c.read(selectedRoomIdProvider), _c);
      expect(c.read(activeRoomIdProvider), _c);
      expect(c.read(splitViewProvider).roomId, _b);
    });

    test('moving it back opens it in the first pane', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier);
      split.openBeside(_b);
      split.moveToFirst();
      expect(c.read(splitViewProvider).isOpen, isFalse);
      expect(c.read(selectedRoomIdProvider), _b);
    });

    test('it goes back to the list it is in', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier);
      split.openBeside(_a);
      c.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      split.moveToFirst();
      expect(c.read(selectedSpaceIdProvider), kOtherRoomsId);
      expect(c.read(selectedRoomIdProvider), _a);
      expect(c.read(selectedRoomIdsProvider)[kHomeSpaceId], isNull);
    });

    test('on Home, the chat beside the overview is the open one', () async {
      final c = await container();
      c.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      final split = c.read(splitViewProvider.notifier);
      split.openBeside(_b);
      expect(c.read(sideCardShowsFollowingProvider), isFalse);
      split.focus(second: false);
      expect(c.read(sideCardShowsFollowingProvider), isTrue);
    });

    test('stepping through the rooms leaves the second one out', () async {
      final c = await container();
      List<String> listed() => [
        for (final list in visibleRoomLists(c.read))
          for (final room in list.rooms) room.id,
      ];
      expect(listed(), contains(_b));
      c.read(splitViewProvider.notifier).openBeside(_b);
      expect(listed(), isNot(contains(_b)));
    });

    test(
      'the list opens rooms in the first pane, whichever has the focus',
      () async {
        final c = await container();
        final split = c.read(splitViewProvider.notifier);
        split.openBeside(_b);

        split.openFromList(spaceId: kOtherRoomsId, roomId: _c);
        expect(c.read(splitViewProvider).roomId, _b);
        expect(c.read(selectedRoomIdProvider), _c);
        expect(c.read(activeRoomIdProvider), _c);
      },
    );

    test('picking a room already on screen only moves the focus', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier);
      split.openBeside(_b);
      split.openFromList(spaceId: kOtherRoomsId, roomId: _a);
      expect(c.read(splitViewProvider).secondFocused, isFalse);
      expect(c.read(visibleRoomIdsProvider), {_a, _b});
      split.openFromList(spaceId: kOtherRoomsId, roomId: _b);
      expect(c.read(splitViewProvider).secondFocused, isTrue);
      expect(c.read(visibleRoomIdsProvider), {_a, _b});
    });

    test('the second pane stays when the first moves onto its room', () async {
      final c = await container();
      c.listen(splitViewProvider, (_, _) {});
      c.read(splitViewProvider.notifier).openBeside(_b);
      c
          .read(selectedRoomIdsProvider.notifier)
          .select(spaceId: kOtherRoomsId, roomId: _b);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(splitViewProvider).roomId, _b);
      expect(c.read(selectedRoomIdProvider), isNull);
      expect(c.read(activeRoomIdProvider), _b);
    });

    test('swapping trades the rooms and keeps the focus on its room', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier);
      split.openBeside(_b);
      split.swap();
      expect(c.read(selectedRoomIdProvider), _b);
      expect(c.read(splitViewProvider).roomId, _a);
      expect(c.read(activeRoomIdProvider), _b);
    });

    test('in a window as narrow as a phone the only chat stays', () async {
      final c = await container();
      c.listen(splitViewProvider, (_, _) {});
      c.read(splitViewProvider.notifier).openBeside(_a);
      c.read(phoneLayoutActiveProvider.notifier).enter();
      await Future<void>.delayed(Duration.zero);
      expect(c.read(selectedRoomIdProvider), _a);
      expect(c.read(splitViewProvider).isOpen, isFalse);
    });

    test('a room that opens after a wait leaves the focus alone', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier)..openBeside(_b);
      split.openFromList(spaceId: kOtherRoomsId, roomId: _c, takeFocus: false);
      expect(c.read(selectedRoomIdProvider), _c);
      expect(c.read(activeRoomIdProvider), _b);

      split
        ..focus(second: false)
        ..openFromList(spaceId: kOtherRoomsId, roomId: _b, takeFocus: false);
      expect(c.read(activeRoomIdProvider), _c);
    });

    test('a wait notices that somebody went to a pane', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier)..openBeside(_b);
      final untouched = split.untouched();
      expect(untouched(), isTrue);
      split.focus(second: true);
      expect(untouched(), isFalse);
    });

    test('a room that changes sides was not opened', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier)..openBeside(_b);
      final opened = c.read(roomsOpenedProvider);
      split
        ..swap()
        ..moveToFirst();
      expect(c.read(roomsOpenedProvider), opened);
    });

    test('closing leaves the first pane as it was', () async {
      final c = await container();
      final split = c.read(splitViewProvider.notifier);
      split.openBeside(_b);
      split.close();
      expect(c.read(splitViewProvider).isOpen, isFalse);
      expect(c.read(activeRoomIdProvider), _a);
      expect(c.read(visibleRoomIdsProvider), {_a});
    });

    test('the split fraction is kept and kept within limits', () {
      expect(
        ShellPrefs.fromJson({'splitFraction': 0.3}).splitFraction,
        closeTo(0.3, 1e-9),
      );
      expect(ShellPrefs.fromJson({'splitFraction': 5}).splitFraction, 0.8);
      expect(
        ShellPrefs.fromJson({'splitFraction': 'x'}).splitFraction,
        kDefaultSplitFraction,
      );
    });
  });

  group('two chats side by side', () {
    Future<ProviderContainer> pump(
      WidgetTester tester, {
      Size size = const Size(1600, 900),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({
        'shell_prefs_v1': jsonEncode({'sideCardOpen': false}),
      });
      final prefs = await SharedPreferences.getInstance();
      final theme = buildThemeData(AppPalettes.dark, AppMetrics.standard);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
            timelineControllerProvider.overrideWith((ref, roomId) {
              final timeline = _Timeline(client: client, roomId: roomId);
              ref.onDispose(timeline.dispose);
              unawaited(timeline.start());
              return timeline;
            }),
          ],
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(body: FloatingShell(layout: AppLayout.simple)),
          ),
        ),
      );
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      c.read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('room_tile_$_a')));
      await tester.pumpAndSettle();
      return c;
    }

    Future<void> ctrlTap(WidgetTester tester, Finder finder) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(finder);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('Ctrl-click opens a room beside the chat, the X closes it', (
      tester,
    ) async {
      final c = await pump(tester);
      expect(find.byKey(const Key('split_chat_area')), findsNothing);

      await ctrlTap(tester, find.byKey(const Key('room_tile_$_b')));
      expect(find.byKey(const Key('split_chat_area')), findsOneWidget);
      expect(c.read(selectedRoomIdProvider), _a);
      expect(c.read(splitViewProvider).roomId, _b);
      // Each pane has its own header and composer.
      expect(find.byKey(const Key('chat_header_card')), findsNWidgets(2));

      await tester.tap(find.byKey(const Key('split_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('split_chat_area')), findsNothing);
      expect(c.read(selectedRoomIdProvider), _a);
    });

    testWidgets('the first chat keeps what is typed when the second opens', (
      tester,
    ) async {
      await pump(tester);
      Finder composerIn(Key key) => find.descendant(
        of: find.byKey(key),
        matching: find.byWidgetPredicate(
          (w) => w is EditableText && !w.readOnly,
        ),
      );
      final composer = composerIn(const Key('floating_chat_area'));
      expect(composer, findsOneWidget);
      await tester.enterText(composer, 'half a thought');
      await tester.pump();

      await ctrlTap(tester, find.byKey(const Key('room_tile_$_b')));
      final first = composerIn(const Key('split_pane_first'));
      expect(
        tester.widget<EditableText>(first).controller.text,
        'half a thought',
      );

      await tester.tap(find.byKey(const Key('split_close')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(composer).controller.text,
        'half a thought',
      );
    });

    testWidgets('the room menu offers to open a room beside the chat', (
      tester,
    ) async {
      final c = await pump(tester);
      await tester.tap(
        find.byKey(const Key('room_tile_$_c')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('room_menu_open_beside')));
      await tester.pumpAndSettle();
      expect(c.read(splitViewProvider).roomId, _c);
      expect(find.byKey(const Key('split_chat_area')), findsOneWidget);
    });

    testWidgets('a click in a pane focuses it, and the list follows', (
      tester,
    ) async {
      final c = await pump(tester);
      await ctrlTap(tester, find.byKey(const Key('room_tile_$_b')));
      expect(c.read(activeRoomIdProvider), _b);

      await tester.tapAt(
        tester.getCenter(find.byKey(const Key('split_pane_first'))),
      );
      await tester.pumpAndSettle();
      expect(c.read(activeRoomIdProvider), _a);

      await tester.tap(find.byKey(const Key('room_tile_$_c')));
      await tester.pumpAndSettle();
      expect(c.read(selectedRoomIdProvider), _c);
      expect(c.read(splitViewProvider).roomId, _b);
    });

    Finder headerIn(String pane) => find.descendant(
      of: find.byKey(Key(pane)),
      matching: find.byType(ChatHeader),
    );

    testWidgets('a header dragged to the right edge keeps the chat there', (
      tester,
    ) async {
      final c = await pump(tester);
      final area = tester.getRect(find.byKey(const Key('floating_chat_area')));
      final header = tester.getTopLeft(find.byType(ChatHeader));
      final drag = await tester.startGesture(
        header + const Offset(60, 20),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(40, 30));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pane_drag_ghost')), findsOneWidget);
      expect(find.text('Keep here'), findsOneWidget);

      await drag.moveTo(area.centerRight - const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(find.text('Keep Alpha here'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pane_drop_zone')), findsNothing);
      expect(c.read(splitViewProvider).roomId, _a);
      expect(find.byKey(const Key('room_beside_$_a')), findsOneWidget);

      // The list opens beside it, not in its place.
      await tester.tap(find.byKey(const Key('room_tile_$_b')));
      await tester.pumpAndSettle();
      expect(c.read(selectedRoomIdProvider), _b);
      expect(c.read(splitViewProvider).roomId, _a);

      // The first one's header over the second: they trade places.
      final swap = await tester.startGesture(
        tester.getTopLeft(headerIn('split_pane_first')) + const Offset(60, 20),
        kind: PointerDeviceKind.mouse,
      );
      await swap.moveBy(const Offset(40, 30));
      await tester.pump();
      await swap.moveTo(
        tester.getCenter(find.byKey(const Key('split_pane_second'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('Trade places'), findsOneWidget);
      await swap.up();
      await tester.pumpAndSettle();
      expect(c.read(selectedRoomIdProvider), _a);
      expect(c.read(splitViewProvider).roomId, _b);

      // And the second one's to the left: one chat again.
      final back = await tester.startGesture(
        tester.getTopLeft(headerIn('split_pane_second')) + const Offset(60, 20),
        kind: PointerDeviceKind.mouse,
      );
      await back.moveBy(const Offset(-20, 30));
      await tester.pump();
      await back.moveTo(
        tester.getCenter(find.byKey(const Key('split_pane_first'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('Open on the left again'), findsOneWidget);
      await back.up();
      await tester.pumpAndSettle();
      expect(c.read(splitViewProvider).isOpen, isFalse);
      expect(c.read(selectedRoomIdProvider), _b);
    });

    testWidgets('the empty part of the header drags, and what is typed moves '
        'along', (tester) async {
      final c = await pump(tester);
      final composer = find.descendant(
        of: find.byKey(const Key('floating_chat_area')),
        matching: find.byWidgetPredicate(
          (w) => w is EditableText && !w.readOnly,
        ),
      );
      await tester.enterText(composer, 'half a thought');
      final state = tester.state(composer);
      final area = tester.getRect(find.byKey(const Key('floating_chat_area')));
      final drag = await tester.startGesture(
        tester.getCenter(find.byType(ChatHeader)),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(20, 30));
      await tester.pump();
      await drag.moveTo(area.centerRight - const Offset(80, 0));
      await tester.pumpAndSettle();
      await drag.up();
      await tester.pumpAndSettle();
      expect(c.read(splitViewProvider).roomId, _a);
      expect(tester.state(composer), same(state));
    });

    testWidgets('a click that slips on the header\'s end moves nothing', (
      tester,
    ) async {
      final c = await pump(tester);
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('chat_header_side_card'))),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(8, 0));
      await tester.pump();
      await drag.moveBy(const Offset(4, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(c.read(splitViewProvider).isOpen, isFalse);
      expect(c.read(selectedRoomIdProvider), _a);
      // The button still got its click.
      expect(c.read(sideCardShownProvider), isTrue);
    });

    testWidgets('going to the overview on the left makes it the active side', (
      tester,
    ) async {
      final c = await pump(tester);
      c.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      c.read(splitViewProvider.notifier).openBeside(_b);
      await tester.pumpAndSettle();
      expect(c.read(activeRoomIdProvider), _b);
      await tester.tap(find.byKey(const Key('room_card_overview')));
      await tester.pumpAndSettle();
      expect(c.read(splitViewProvider).roomId, _b);
      expect(c.read(activeRoomIdProvider), isNull);
    });

    group('a room opened on the left takes the keyboard off the right', () {
      Finder right() => find.descendant(
        of: find.byKey(const Key('split_pane_second')),
        matching: find.byWidgetPredicate(
          (w) => w is EditableText && !w.readOnly,
        ),
      );
      bool typing(WidgetTester tester) =>
          tester.widget<EditableText>(right()).focusNode.hasFocus;

      Future<ProviderContainer> typeRight(WidgetTester tester) async {
        final c = await pump(tester);
        await ctrlTap(tester, find.byKey(const Key('room_tile_$_b')));
        await tester.tap(right());
        await tester.pumpAndSettle();
        expect(typing(tester), isTrue);
        return c;
      }

      void open(ProviderContainer c) => c
          .read(splitViewProvider.notifier)
          .openFromList(spaceId: kOtherRoomsId, roomId: _a);

      testWidgets('by shortcut', (tester) async {
        final c = await typeRight(tester);
        open(c);
        await tester.pumpAndSettle();
        expect(typing(tester), isFalse);
        expect(c.read(activeRoomIdProvider), _a);
      });

      testWidgets('from a card that hands the keyboard back', (tester) async {
        final c = await typeRight(tester);
        final context = tester.element(find.byType(FloatingShell));
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => const Material(child: TextField(autofocus: true)),
          ),
        );
        await tester.pumpAndSettle();
        expect(typing(tester), isFalse);
        Navigator.of(context).pop();
        open(c);
        await tester.pumpAndSettle();
        expect(typing(tester), isFalse);
        expect(c.read(activeRoomIdProvider), _a);
        // Asked for, it comes back.
        await tester.tap(right());
        await tester.pumpAndSettle();
        expect(typing(tester), isTrue);
        expect(c.read(activeRoomIdProvider), _b);
      });

      testWidgets('and the other way round as the split opens', (tester) async {
        final c = await pump(tester);
        final left = find.descendant(
          of: find.byKey(const Key('floating_chat_area')),
          matching: find.byWidgetPredicate(
            (w) => w is EditableText && !w.readOnly,
          ),
        );
        await tester.tap(left);
        await tester.pumpAndSettle();
        final node = tester.widget<EditableText>(left).focusNode;
        expect(node.hasFocus, isTrue);
        final context = tester.element(find.byType(FloatingShell));
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => const Material(child: TextField(autofocus: true)),
          ),
        );
        await tester.pumpAndSettle();
        Navigator.of(context).pop();
        c.read(splitViewProvider.notifier).openBeside(_b);
        await tester.pumpAndSettle();
        expect(c.read(activeRoomIdProvider), _b);
        expect(node.hasFocus, isFalse);
      });

      testWidgets('and a send that ends late does not fetch it back', (
        tester,
      ) async {
        final c = await typeRight(tester);
        final gate = sendGate = Completer<void>();
        addTearDown(() => sendGate = null);
        await tester.enterText(right(), 'hello');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(tester.widget<EditableText>(right()).controller.text, isEmpty);
        open(c);
        // Not until all is still: the send button spins.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        gate.complete();
        await tester.pumpAndSettle();
        expect(typing(tester), isFalse);
        expect(c.read(activeRoomIdProvider), _a);
      });

      testWidgets('and a chat that trades places leaves it behind', (
        tester,
      ) async {
        final c = await typeRight(tester);
        final node = tester.widget<EditableText>(right()).focusNode;
        c.read(splitViewProvider.notifier).openBeside(_a);
        await tester.pumpAndSettle();
        expect(c.read(selectedRoomIdProvider), _b);
        expect(c.read(activeRoomIdProvider), _a);
        expect(node.hasFocus, isFalse);
      });

      testWidgets('but the swap button keeps it', (tester) async {
        final c = await typeRight(tester);
        c.read(splitViewProvider.notifier).swap();
        await tester.pumpAndSettle();
        expect(c.read(activeRoomIdProvider), _b);
        final left = find.descendant(
          of: find.byKey(const Key('split_pane_first')),
          matching: find.byWidgetPredicate(
            (w) => w is EditableText && !w.readOnly,
          ),
        );
        expect(tester.widget<EditableText>(left).focusNode.hasFocus, isTrue);
      });
    });

    testWidgets('in portrait the side card makes way for the zone', (
      tester,
    ) async {
      final c = await pump(tester);
      tester.view.physicalSize = const Size(760, 1000);
      await tester.pumpAndSettle();
      c
          .read(shellPrefsProvider.notifier)
          .update((p) => p.copyWith(sideCardOpen: true));
      await tester.pumpAndSettle();
      final area = tester.getRect(find.byKey(const Key('floating_chat_area')));
      final drag = await tester.startGesture(
        tester.getTopLeft(find.byType(ChatHeader)) + const Offset(60, 20),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(20, 30));
      await tester.pumpAndSettle();
      // Neither the card nor its edge is in the way.
      expect(find.byKey(const Key('side_card_edge')), findsNothing);
      await drag.moveTo(area.centerRight - const Offset(80, 0));
      await tester.pumpAndSettle();
      await drag.up();
      await tester.pumpAndSettle();
      expect(c.read(splitViewProvider).roomId, _a);
    });

    testWidgets('a header let go elsewhere changes nothing', (tester) async {
      final c = await pump(tester);
      final drag = await tester.startGesture(
        tester.getTopLeft(find.byType(ChatHeader)) + const Offset(60, 20),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(60, 80));
      await tester.pumpAndSettle();
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pane_drop_zone')), findsNothing);
      expect(c.read(splitViewProvider).isOpen, isFalse);
      expect(c.read(selectedRoomIdProvider), _a);
    });

    testWidgets('a room left while its header is dragged ends the drag', (
      tester,
    ) async {
      final c = await pump(tester);
      final drag = await tester.startGesture(
        tester.getTopLeft(find.byType(ChatHeader)) + const Offset(60, 20),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(60, 80));
      await tester.pump();
      c.read(selectedRoomIdsProvider.notifier).clear(kOtherRoomsId);
      await tester.pumpAndSettle();
      expect(find.byType(ChatHeader), findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(c.read(paneDragProvider), isNull);
      expect(find.byKey(const Key('pane_drop_zone')), findsNothing);
    });

    testWidgets('the edge between the chats drags and resets', (tester) async {
      final c = await pump(tester);
      await ctrlTap(tester, find.byKey(const Key('room_tile_$_b')));

      final edge = tester.getCenter(find.byKey(const Key('split_edge')));
      final drag = await tester.startGesture(edge);
      await drag.moveBy(const Offset(40, 0));
      await drag.moveBy(const Offset(60, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      final moved = c.read(shellPrefsProvider).splitFraction;
      expect(moved, greaterThan(kDefaultSplitFraction));
      expect(
        c.read(prefsProvider).getString('shell_prefs_v1'),
        contains('"splitFraction"'),
      );

      final at = tester.getCenter(find.byKey(const Key('split_edge')));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(c.read(shellPrefsProvider).splitFraction, kDefaultSplitFraction);
    });
  });
}
