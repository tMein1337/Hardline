// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/features/common/hoverable.dart';
import 'package:hardline/features/shell/app_shortcuts.dart';
import 'package:hardline/features/shell/floating/dock_entries_provider.dart';
import 'package:hardline/features/shell/floating/floating_card.dart';
import 'package:hardline/features/shell/floating/floating_shell.dart';
import 'package:hardline/features/shell/floating/dm_drag.dart';
import 'package:hardline/features/shell/floating/pinned_dms.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/shell/floating/space_dock.dart';
import 'package:hardline/features/shell/room_navigation.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _space = '!space:example.org';
const _inSpace = '!inspace:example.org';
const _loose = '!loose:example.org';
const _dm = '!dm:example.org';
const _friend = '@friend:example.org';

void main() {
  late FakeMatrixClient client;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_space, name: 'Games', space: true);
    client.addRoom(_inSpace, name: 'Lobby');
    client.child(_space, _inSpace);
    client.addRoom(_loose, name: 'Loose ends');
    client.addRoom(_dm, members: [_friend]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _friend: [_dm],
      },
    );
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
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('ShellPrefs', () {
    test('round-trips through JSON', () {
      const prefs = ShellPrefs(
        dockAutoHide: false,
        fillHeight: 140,
        showForYou: false,
        sideCardOpen: true,
        sideTab: SideTab.activity,
        secondTab: SideTab.members,
        portraitBelow: 1000,
      );
      expect(
        ShellPrefs.fromJson(
          jsonDecode(jsonEncode(prefs.toJson())) as Map<String, Object?>,
        ),
        prefs,
      );
    });

    test('falls back to defaults for junk', () {
      final prefs = ShellPrefs.fromJson({
        'dockAutoHide': 'yes',
        'portraitBelow': 1e9,
        'sideTab': 'nonsense',
        'fillHeight': 'tall',
      });
      expect(prefs.dockAutoHide, isTrue);
      expect(prefs.portraitBelow, kPortraitRange.$2);
      expect(prefs.sideTab, SideTab.members);
      expect(prefs.fillHeight, isNull);
    });

    test('knows the Threads tab', () {
      final prefs = ShellPrefs.fromJson({'sideTab': 'threads'});
      expect(prefs.sideTab, SideTab.threads);
    });

    test('never shows one tab in both cards', () {
      final prefs = ShellPrefs.fromJson({
        'sideTab': 'activity',
        'secondTab': 'activity',
      });
      expect(prefs.secondTab, isNot(prefs.sideTab));
    });

    test('picking the other card\'s tab swaps them', () async {
      final c = await container();
      await c.read(shellPrefsProvider.notifier).showTab(SideTab.activity);
      final prefs = c.read(shellPrefsProvider);
      expect(prefs.sideTab, SideTab.activity);
      expect(prefs.secondTab, SideTab.members);
    });

    test('window shapes follow the limits', () {
      const prefs = ShellPrefs();
      expect(WindowShape.of(800, prefs), WindowShape.portrait);
      expect(WindowShape.of(1440, prefs), WindowShape.normal);
      expect(WindowShape.of(3440, prefs), WindowShape.ultrawide);
    });
  });

  group('dock entries', () {
    test('Home, Other rooms, then the spaces', () async {
      final c = await container();
      final ids = c.read(dockEntriesProvider).items.map((e) => e.id);
      expect(ids, [kHomeSpaceId, kOtherRoomsId, _space]);
    });

    test('Home lists direct chats, Other rooms the rest', () async {
      final c = await container();
      List<String> rooms(String id) =>
          c.read(floatingRoomListProvider(id)).items.map((r) => r.id).toList();
      expect(rooms(kHomeSpaceId), [_dm]);
      expect(rooms(kOtherRoomsId), [_loose]);
      expect(rooms(_space), [_inSpace]);
    });

    test('a pinned direct chat gets a dock entry', () async {
      final c = await container();
      expect(c.read(pinnedDockDmsProvider).items, isEmpty);
      await c.read(pinnedDmsProvider.notifier).toggle(_dm);
      expect(c.read(pinnedDockDmsProvider).items.map((r) => r.id), [_dm]);
      await c.read(pinnedDmsProvider.notifier).toggle(_dm);
      expect(c.read(pinnedDockDmsProvider).items, isEmpty);
    });

    test('rooms are found where the dock files them', () async {
      expect(placeOfRoom(client, _dm), kHomeSpaceId);
      expect(placeOfRoom(client, _loose), kOtherRoomsId);
      expect(placeOfRoom(client, _inSpace), _space);
    });

    test('the two pin zones are independent', () async {
      final c = await container();
      await c.read(pinnedDmsProvider.notifier).place(_dm, 0);
      await c.read(pinnedTopDmsProvider.notifier).place(_dm, 0);
      expect(c.read(pinnedZoneDmsProvider(PinZone.dock)).items, hasLength(1));
      expect(c.read(pinnedZoneDmsProvider(PinZone.top)).items, hasLength(1));
      await c.read(pinnedDmsProvider.notifier).unpin(_dm);
      expect(c.read(pinnedDockDmsProvider).items, isEmpty);
      expect(c.read(pinnedTopDmsProvider), [_dm]);
      expect(
        c
            .read(prefsProvider)
            .getStringList('pinned_dms_top_v1:@me:example.org'),
        [_dm],
      );
    });

    test('stepping through Home visits top pins first, as drawn', () async {
      const other = '!other:example.org';
      const pal = '@pal:example.org';
      client.addRoom(other, members: [pal]);
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          _friend: [_dm],
          pal: [other],
        },
      );
      final c = await container({
        'pinned_dms_top_v1:@me:example.org': [other],
      });
      final home = visibleRoomLists(
        c.read,
      ).firstWhere((l) => l.spaceId == kHomeSpaceId);
      final ids = [for (final room in home.rooms) room.id];
      expect(ids.first, other);
      expect(ids.where((id) => id == other), hasLength(1));
      expect(ids, contains(_dm));
    });

    test('placing a pinned chat again moves it', () async {
      final c = await container();
      final pins = c.read(pinnedTopDmsProvider.notifier);
      await pins.place('!a:x', 0);
      await pins.place('!b:x', 1);
      await pins.place('!c:x', 2);
      await pins.place('!c:x', 0);
      expect(c.read(pinnedTopDmsProvider), ['!c:x', '!a:x', '!b:x']);
      await pins.place('!a:x', 99);
      expect(c.read(pinnedTopDmsProvider), ['!c:x', '!b:x', '!a:x']);
    });
  });

  group('floating shell', () {
    Future<void> pump(
      WidgetTester tester, {
      Size size = const Size(1440, 900),
      AppLayout layout = AppLayout.simple,
      Map<String, Object> values = const {},
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(values);
      final prefs = await SharedPreferences.getInstance();
      final theme = buildThemeData(AppPalettes.dark, AppMetrics.standard);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
          ],
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: AppShortcuts(child: FloatingShell(layout: layout)),
            ),
          ),
        ),
      );
      // Other rooms has no overview page, which keeps the base plate simple.
      ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      ).read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
      await tester.pumpAndSettle();
    }

    double dockOpacity(WidgetTester tester) => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(const Key('dock_pin')),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;

    testWidgets('the dock hides by default and the room card stays', (
      tester,
    ) async {
      await pump(tester);
      expect(dockOpacity(tester), 0);
      expect(find.text('Loose ends'), findsOneWidget);
      expect(find.byKey(const Key('user_card')), findsOneWidget);
    });

    testWidgets('Home shows its cards, and the side card who you follow', (
      tester,
    ) async {
      await pump(
        tester,
        values: {
          'shell_prefs_v1': jsonEncode({'sideCardOpen': true}),
        },
      );
      ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      ).read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_view')), findsOneWidget);
      expect(find.byKey(const Key('room_card_overview')), findsOneWidget);
      expect(find.byKey(const Key('side_following')), findsOneWidget);
    });

    testWidgets('the overview has its own side card button', (tester) async {
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      container.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      await tester.pumpAndSettle();
      expect(container.read(shellPrefsProvider).sideCardOpen, isFalse);

      await tester.tap(find.byKey(const Key('overview_side_card')));
      await tester.pumpAndSettle();
      expect(container.read(shellPrefsProvider).sideCardOpen, isTrue);
      expect(find.byKey(const Key('side_following')), findsOneWidget);
    });

    testWidgets('a space has an Overview row that leads back to its rooms', (
      tester,
    ) async {
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      container.read(selectedSpaceIdProvider.notifier).select(_space);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lobby'));
      await tester.pumpAndSettle();
      expect(container.read(selectedRoomIdProvider), isNotNull);

      await tester.tap(find.byKey(const Key('room_card_overview')));
      await tester.pumpAndSettle();
      expect(container.read(selectedRoomIdProvider), isNull);
    });

    testWidgets('Ctrl+K and the search button open the search card', (
      tester,
    ) async {
      await pump(tester);
      expect(find.byKey(const Key('search_card')), findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_card')), findsOneWidget);
      // A second Ctrl+K over the open card opens nothing more.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_card')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_card')), findsNothing);

      await tester.tap(find.byKey(const Key('room_card_search')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_card')), findsOneWidget);
    });

    Future<void> chord(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool alt = false,
      bool shift = false,
      bool control = false,
    }) async {
      final held = [
        if (control) LogicalKeyboardKey.controlLeft,
        if (alt) LogicalKeyboardKey.altLeft,
        if (shift) LogicalKeyboardKey.shiftLeft,
      ];
      for (final k in held) {
        await tester.sendKeyDownEvent(k);
      }
      await tester.sendKeyEvent(key);
      for (final k in held.reversed) {
        await tester.sendKeyUpEvent(k);
      }
      await tester.pumpAndSettle();
    }

    testWidgets('Alt+arrows walk the room list', (tester) async {
      client.addRoom('!second:example.org', name: 'Second');
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final order = [
        for (final room
            in container.read(floatingRoomListProvider(kOtherRoomsId)).items)
          room.id,
      ];
      expect(order, hasLength(2));

      await chord(tester, LogicalKeyboardKey.arrowDown, alt: true);
      expect(container.read(selectedRoomIdProvider), order.first);
      await chord(tester, LogicalKeyboardKey.arrowDown, alt: true);
      expect(container.read(selectedRoomIdProvider), order.last);
      // The end of the list stays put.
      await chord(tester, LogicalKeyboardKey.arrowDown, alt: true);
      expect(container.read(selectedRoomIdProvider), order.last);
      await chord(tester, LogicalKeyboardKey.arrowUp, alt: true);
      expect(container.read(selectedRoomIdProvider), order.first);
    });

    testWidgets('Alt+Shift+Down jumps to an unread room in another space', (
      tester,
    ) async {
      client.getRoomById(_inSpace)!.notificationCount = 3;
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      await chord(tester, LogicalKeyboardKey.arrowDown, alt: true, shift: true);
      expect(container.read(selectedSpaceIdProvider), _space);
      expect(container.read(selectedRoomIdProvider), _inSpace);
    });

    testWidgets('Ctrl+/ shows the shortcuts', (tester) async {
      await pump(tester);
      await chord(tester, LogicalKeyboardKey.slash, control: true);
      expect(find.byKey(const Key('shortcuts_overview')), findsOneWidget);
      expect(find.text('Next unread room'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shortcuts_overview')), findsNothing);
    });

    testWidgets('Ctrl+K with nothing typed offers the room before', (
      tester,
    ) async {
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      openRoomIn(container, _loose);
      await tester.pumpAndSettle();
      openRoomIn(container, _inSpace);
      await tester.pumpAndSettle();

      await chord(tester, LogicalKeyboardKey.keyK, control: true);
      expect(find.byKey(const Key('search_card')), findsOneWidget);
      expect(find.byKey(const Key('search_result_room:$_loose')), findsOne);
      // The open room is not offered.
      expect(
        find.byKey(const Key('search_result_room:$_inSpace')),
        findsNothing,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(container.read(selectedRoomIdProvider), _loose);
    });

    testWidgets('clicking the space name pins the dock, again unpins it', (
      tester,
    ) async {
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('room_card_space_name'))),
      );
      await tester.tap(find.byKey(const Key('room_card_space_name')));
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);
      expect(container.read(shellPrefsProvider).dockAutoHide, isFalse);

      await tester.tap(find.byKey(const Key('dock_$_space')));
      await tester.pumpAndSettle();
      expect(find.text('Lobby'), findsOneWidget);
      expect(dockOpacity(tester), 1);

      await tester.tap(find.byKey(const Key('room_card_space_name')));
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
      expect(container.read(shellPrefsProvider).dockAutoHide, isTrue);
    });

    testWidgets('resting on the left edge brings the dock out', (tester) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: const Offset(kDockHoverStripWidth / 2, 300),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(dockOpacity(tester), 0);
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      await mouse.moveTo(tester.getCenter(find.byKey(const Key('dock_pin'))));
      await tester.pump();
      await mouse.moveTo(const Offset(900, 450));
      await tester.pump(kDockCloseDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
    });

    testWidgets('the dock stays while the pointer is on it', (tester) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(6, 300));
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      // Past the strip that brought it out, still on the dock.
      final dockX = kCardMargin + kDockWidth - 6;
      expect(dockX, greaterThan(kDockHoverStripWidth));
      await mouse.moveTo(Offset(dockX, 300));
      await tester.pump(kDockCloseDelay * 2);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      // Off the dock: it goes after the usual delay.
      await mouse.moveTo(const Offset(kDockOpenStripWidth + 40, 300));
      await tester.pump(const Duration(milliseconds: 100));
      expect(dockOpacity(tester), 1);
      await tester.pump(kDockCloseDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
    });

    testWidgets('picking a space keeps a hovered dock out', (tester) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(6, 300));
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      final space = tester.getCenter(find.byKey(const Key('dock_$_space')));
      await mouse.moveTo(space);
      await tester.pump();
      await mouse.down(space);
      await mouse.up();
      await tester.pump(kDockCloseDelay * 2);
      await tester.pumpAndSettle();
      expect(find.text('Lobby'), findsOneWidget);
      expect(dockOpacity(tester), 1);

      await mouse.moveTo(const Offset(900, 450));
      await tester.pump(kDockCloseDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
    });

    testWidgets('going straight to the edge still brings the dock out', (
      tester,
    ) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      // From the room card, across the strip and the card margin, in less
      // than the open delay, then resting a few pixels from the edge.
      await mouse.addPointer(location: const Offset(120, 300));
      await tester.pump();
      for (final x in [60.0, 20.0, 10.0, 6.0]) {
        await mouse.moveTo(Offset(x, 300));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      // Resting there, left of the dock card that slid in: it stays.
      await tester.pump(kDockCloseDelay * 3);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);
    });

    testWidgets('passing over the edge without resting does nothing', (
      tester,
    ) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(120, 300));
      await tester.pump();
      await mouse.moveTo(const Offset(6, 300));
      await tester.pump(const Duration(milliseconds: 100));
      await mouse.moveTo(const Offset(200, 300));
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
    });

    testWidgets('the dock goes again when the pointer never touches it', (
      tester,
    ) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      // At the very edge, left of the dock itself.
      await mouse.addPointer(location: const Offset(1, 300));
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      await mouse.moveTo(const Offset(900, 450));
      await tester.pump(kDockCloseDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
    });

    testWidgets('the room card does not hide the hover strip', (tester) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      // Over the room card's own left padding, not the bare window edge.
      await mouse.addPointer(
        location: const Offset(kDockHoverStripWidth - 2, 300),
      );
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);
    });

    testWidgets('leaving the window through the left edge does nothing', (
      tester,
    ) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(30, 300));
      await tester.pump();
      await mouse.moveTo(const Offset(6, 300));
      await tester.pump(const Duration(milliseconds: 60));
      // Straight on past the window edge, as onto a macOS Dock beside it.
      await mouse.moveTo(const Offset(0, 300));
      await mouse.removePointer();
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
    });

    testWidgets('an open dock goes when the pointer leaves the window', (
      tester,
    ) async {
      await pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(6, 300));
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      await mouse.removePointer();
      await tester.pump(kDockCloseDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
    });

    testWidgets('the room card edge drags, and a double click resets it', (
      tester,
    ) async {
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final edge = tester.getCenter(find.byKey(const Key('room_card_edge')));
      // Grabbed a few pixels off the exact edge.
      final drag = await tester.startGesture(edge + const Offset(4, 0));
      await drag.moveBy(const Offset(30, 0));
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(container.read(shellPrefsProvider).roomCardWidth, 352);
      await drag.up();
      await tester.pumpAndSettle();
      expect(
        container.read(prefsProvider).getString('shell_prefs_v1'),
        contains('"roomCardWidth":352.0'),
      );

      final moved = tester.getCenter(find.byKey(const Key('room_card_edge')));
      await tester.tapAt(moved);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(moved);
      await tester.pumpAndSettle();
      expect(
        container.read(shellPrefsProvider).roomCardWidth,
        kDefaultRoomCardWidth,
      );
    });

    testWidgets('the side card edge drags the other way, within limits', (
      tester,
    ) async {
      await pump(
        tester,
        values: {
          'shell_prefs_v1': jsonEncode({'sideCardOpen': true}),
        },
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final edge = tester.getCenter(find.byKey(const Key('side_card_edge')));
      final drag = await tester.startGesture(edge);
      await drag.moveBy(const Offset(-40, 0));
      await drag.moveBy(const Offset(-60, 0));
      await tester.pump();
      expect(container.read(shellPrefsProvider).sideCardWidth, 400);

      await drag.moveBy(const Offset(2000, 0));
      await tester.pump();
      expect(
        container.read(shellPrefsProvider).sideCardWidth,
        kSideCardRange.$1,
      );
      await drag.up();
      await tester.pumpAndSettle();
    });

    testWidgets('side card tabs show icons, the open one its name too', (
      tester,
    ) async {
      await pump(
        tester,
        values: {
          'shell_prefs_v1': jsonEncode({
            'sideCardOpen': true,
            'sideCardWidth': kSideCardRange.$1,
          }),
        },
      );
      final card = find.byKey(const Key('side_card'));
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(inCard('Members'), findsOneWidget);
      expect(inCard('Media'), findsNothing);
      expect(find.byTooltip('Media'), findsOneWidget);

      await tester.tap(find.byKey(const Key('side_tab_1_media')));
      await tester.pumpAndSettle();
      expect(inCard('Media'), findsOneWidget);
      expect(inCard('Members'), findsNothing);

      // Even at the narrowest width every tab is in view, none cut off.
      final strip = tester.getRect(card);
      for (final tab in SideTab.shown) {
        final rect = tester.getRect(find.byKey(Key('side_tab_1_${tab.name}')));
        expect(rect.left, greaterThanOrEqualTo(strip.left));
        expect(rect.right, lessThanOrEqualTo(strip.right));
        expect(rect.width, greaterThanOrEqualTo(28));
      }
      expect(tester.takeException(), isNull);

      // A screen reader can switch tabs too.
      final semantics = tester.ensureSemantics();
      final node = tester.getSemantics(
        find.byKey(const Key('side_tab_1_threads')),
      );
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(inCard('Threads'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the conversation keeps the same gap to the cards either '
        'side', (tester) async {
      await pump(
        tester,
        values: {
          'shell_prefs_v1': jsonEncode({'sideCardOpen': true}),
        },
      );
      final room = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const Key('room_card_space_name')),
              matching: find.byType(FloatingCard),
            )
            .first,
      );
      final side = tester.getRect(find.byKey(const Key('side_card')));
      final chat = tester.getRect(find.byKey(const Key('floating_chat_area')));
      // The chat's own cards keep kCardMargin inside this area on both
      // sides, so the area meets the cards on both sides.
      expect(chat.left, room.right);
      expect(chat.right, side.left);
    });

    testWidgets('an ultrawide window pins the dock and opens the side card, '
        'and both can still be put away', (tester) async {
      await pump(tester, size: const Size(3440, 1200));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      expect(dockOpacity(tester), 1);
      expect(find.byKey(const Key('side_card')), findsOneWidget);
      expect(container.read(sideCardShownProvider), isTrue);

      // The button closes it there too, without touching the choice for
      // narrower windows.
      await tester.tap(find.byKey(const Key('overview_side_card')));
      await tester.pumpAndSettle();
      final prefs = container.read(shellPrefsProvider);
      expect(prefs.sideCardOpenWide, isFalse);
      expect(prefs.sideCardOpen, isFalse);
      expect(container.read(sideCardShownProvider), isFalse);
      await tester.tap(find.byKey(const Key('overview_side_card')));
      await tester.pumpAndSettle();
      expect(container.read(shellPrefsProvider).sideCardOpenWide, isTrue);

      // The dock's pin unpins it for ultrawide windows only.
      await tester.tap(find.byKey(const Key('dock_pin')));
      await tester.pumpAndSettle();
      expect(container.read(shellPrefsProvider).dockAutoHideWide, isTrue);
      expect(container.read(shellPrefsProvider).dockAutoHide, isTrue);
      expect(dockOpacity(tester), 0);
    });

    testWidgets('a pinned dock stays out', (tester) async {
      await pump(
        tester,
        values: {
          'shell_prefs_v1': jsonEncode({'dockAutoHide': false}),
        },
      );
      expect(dockOpacity(tester), 1);
    });

    // Opens the background card from the right-click menu of [entry], and
    // gives where the card is.
    Future<Rect> openBackgroundCard(WidgetTester tester, Finder entry) async {
      await tester.tap(entry, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      final entryInMenu = find.byKey(const Key('room_menu_background'));
      await tester.ensureVisible(entryInMenu);
      await tester.pumpAndSettle();
      await tester.tap(entryInMenu);
      await tester.pumpAndSettle();
      return tester.getRect(
        find.ancestor(
          of: find.byKey(const Key('room_background_card')),
          matching: find.byType(ContextCardSurface),
        ),
      );
    }

    Rect cardOf(WidgetTester tester, Finder entry) => tester.getRect(
      find.ancestor(of: entry, matching: find.byType(FloatingCard)).first,
    );

    bool held(WidgetTester tester, Finder entry) => tester
        .widget<Hoverable>(
          find
              .descendant(
                of: entry,
                matching: find.byType(Hoverable),
                matchRoot: true,
              )
              .first,
        )
        .held;

    testWidgets('the background card opens beside the room, not at the click', (
      tester,
    ) async {
      await pump(tester);
      final row = find.byKey(const Key('room_tile_$_loose'));
      final card = await openBackgroundCard(tester, row);

      expect(card.left, cardOf(tester, row).right + kCardMargin);
      expect(card.top, tester.getRect(row).top);
      // Three tiles in a row: the fourth starts the second one.
      final tiles = [
        for (final kind in ['default', 'none', 'aurora', 'ember'])
          tester.getTopLeft(find.byKey(Key('chat_background_$kind'))),
      ];
      expect(tiles[2].dy, tiles[0].dy);
      expect(tiles[3].dx, tiles[0].dx);
      expect(tiles[3].dy, greaterThan(tiles[0].dy));

      expect(held(tester, row), isTrue);
      await tester.tapAt(const Offset(1400, 850));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('room_background_card')), findsNothing);
      expect(held(tester, row), isFalse);
    });

    testWidgets('the background card slides up where the window ends', (
      tester,
    ) async {
      await pump(tester, size: const Size(1440, 420));
      final row = find.byKey(const Key('room_tile_$_loose'));
      final before = await openBackgroundCard(tester, row);
      expect(before.bottom, lessThanOrEqualTo(420 - 8));

      // The dim slider makes the card taller.
      await tester.tap(find.byKey(const Key('chat_background_ember')));
      await tester.pumpAndSettle();
      final after = tester.getRect(
        find.ancestor(
          of: find.byKey(const Key('chat_background_dim')),
          matching: find.byType(ContextCardSurface),
        ),
      );
      expect(after.height, greaterThan(before.height));
      expect(after.bottom, lessThanOrEqualTo(420 - 8));
      expect(after.left, cardOf(tester, row).right + kCardMargin);
    });

    testWidgets(
      'a space in the dock gets its background card beside the dock',
      (tester) async {
        await pump(
          tester,
          values: {
            'shell_prefs_v1': jsonEncode({'dockAutoHide': false}),
          },
        );
        final button = find.byKey(const Key('dock_$_space'));
        final card = await openBackgroundCard(tester, button);
        expect(card.left, cardOf(tester, button).right + kCardMargin);
        expect(card.top, tester.getRect(button).top);
        expect(held(tester, button), isTrue);
      },
    );

    testWidgets('a dock that came out on hover stays for a space\'s cards', (
      tester,
    ) async {
      await pump(tester);
      final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(6, 300));
      await tester.pump(kDockOpenDelay);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      final button = find.byKey(const Key('dock_$_space'));
      await mouse.moveTo(tester.getCenter(button));
      await tester.pump();
      await mouse.down(tester.getCenter(button));
      await mouse.up();
      await tester.pumpAndSettle();
      final entry = find.byKey(const Key('room_menu_background'));
      await mouse.moveTo(tester.getCenter(entry));
      await tester.pump(kDockCloseDelay * 2);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);

      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.pump(kDockCloseDelay * 2);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 1);
      final card = tester.getRect(
        find.ancestor(
          of: find.byKey(const Key('room_background_card')),
          matching: find.byType(ContextCardSurface),
        ),
      );
      expect(card.left, cardOf(tester, button).right + kCardMargin);

      await mouse.moveTo(const Offset(1300, 800));
      await tester.tapAt(const Offset(1300, 800));
      await tester.pumpAndSettle();
      await tester.pump(kDockCloseDelay * 2);
      await tester.pumpAndSettle();
      expect(dockOpacity(tester), 0);
    });

    testWidgets('the background card finds a room that moved meanwhile', (
      tester,
    ) async {
      const other = '!other:example.org';
      final otherRoom = client.addRoom(other, name: 'Other');
      await pump(tester);
      final row = find.byKey(const Key('room_tile_$_loose'));
      final before = tester.getRect(row).top;
      await tester.tap(row, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();

      // Now a favourite, the other room gets a section above this one.
      await otherRoom.addTag('m.favourite');
      client.synced();
      await tester.pumpAndSettle();
      final after = tester.getRect(row).top;
      expect(after, isNot(before));

      await tester.tap(find.byKey(const Key('room_menu_background')));
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(
              find.ancestor(
                of: find.byKey(const Key('room_background_card')),
                matching: find.byType(ContextCardSurface),
              ),
            )
            .top,
        after,
      );
    });

    testWidgets('a room menu still works when its room has scrolled away', (
      tester,
    ) async {
      final others = [
        for (var i = 0; i < 60; i++)
          client.addRoom('!other$i:example.org', name: 'Other $i'),
      ];
      await pump(tester);
      final row = find.byKey(const Key('room_tile_$_loose'));
      expect(row, findsOneWidget);
      await tester.tap(row, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      for (final room in others) {
        await room.addTag('m.favourite');
      }
      client.synced();
      await tester.pumpAndSettle();
      expect(row, findsNothing);

      await tester.tap(find.byKey(const Key('room_menu_background')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('room_background_card')), findsOneWidget);
    });

    testWidgets('pinned direct chats sit in the dock', (tester) async {
      await pump(
        tester,
        values: {
          'pinned_dms_v1:@me:example.org': [_dm],
        },
      );
      expect(find.byKey(const Key('dock_dm_$_dm')), findsOneWidget);
    });

    Future<void> showHome(WidgetTester tester) async {
      ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      ).read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      await tester.pumpAndSettle();
    }

    testWidgets('chats pinned to the top sit above the others, once', (
      tester,
    ) async {
      await pump(
        tester,
        values: {
          'pinned_dms_top_v1:@me:example.org': [_dm],
        },
      );
      await showHome(tester);
      expect(find.byKey(const Key('top_pin_zone')), findsOneWidget);
      expect(find.byKey(const Key('top_dm_$_dm')), findsOneWidget);
      expect(find.byKey(const Key('room_tile_$_dm')), findsNothing);
    });

    testWidgets('no pins, no drag: the zones take no room', (tester) async {
      await pump(tester);
      await showHome(tester);
      expect(find.byKey(const Key('top_pin_zone')), findsNothing);
      expect(find.byKey(const Key('dock_pin_zone')), findsNothing);
    });

    testWidgets('dragging a chat into the dock pins it there', (tester) async {
      await pump(tester);
      await showHome(tester);
      expect(dockOpacity(tester), 0);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('room_tile_$_dm'))),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(20, 0));
      await tester.pumpAndSettle();
      // The hidden dock comes out, both zones show.
      expect(dockOpacity(tester), 1);
      expect(find.byKey(const Key('dock_pin_zone')), findsOneWidget);
      expect(find.byKey(const Key('top_pin_empty')), findsOneWidget);
      expect(find.byKey(const Key('dm_drag_ghost')), findsOneWidget);

      await gesture.moveTo(
        tester.getCenter(find.byKey(const Key('dock_pin_zone'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pin to the dock'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();

      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      expect(c.read(pinnedDmsProvider), [_dm]);
      expect(find.byKey(const Key('dock_dm_$_dm')), findsOneWidget);
      // Still listed, with a pin saying where else it is.
      expect(find.byKey(const Key('room_pinned_dock_$_dm')), findsOneWidget);
    });

    testWidgets('dragging a chat out of a zone unpins it, with Undo', (
      tester,
    ) async {
      await pump(
        tester,
        values: {
          'pinned_dms_top_v1:@me:example.org': [_dm],
        },
      );
      await showHome(tester);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('top_dm_$_dm'))),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(20, 0));
      await tester.pumpAndSettle();
      // Still over its own zone: letting go here would keep it.
      expect(find.text('Move here'), findsOneWidget);
      await gesture.moveTo(const Offset(900, 500));
      await tester.pumpAndSettle();
      expect(find.text('Release to unpin'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(c.read(pinnedTopDmsProvider), isEmpty);
      expect(find.byKey(const Key('room_tile_$_dm')), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(c.read(pinnedTopDmsProvider), [_dm]);
    });

    testWidgets('a drag whose row is rebuilt away still ends', (tester) async {
      await pump(tester);
      await showHome(tester);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('room_tile_$_dm'))),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(20, 0));
      await tester.pumpAndSettle();
      expect(c.read(dmDragProvider), isNotNull);
      // The list changes under the drag: the row goes away.
      c.read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('room_drag_$_dm')), findsNothing);
      await gesture.moveTo(const Offset(900, 500));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(c.read(dmDragProvider), isNull);
      expect(find.byKey(const Key('dock_pin_zone')), findsNothing);
    });

    testWidgets('another pointer going up leaves the drag running', (
      tester,
    ) async {
      await pump(tester);
      await showHome(tester);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('room_tile_$_dm'))),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(20, 0));
      await tester.pumpAndSettle();
      final other = await tester.startGesture(const Offset(900, 500));
      await other.up();
      await tester.pumpAndSettle();
      expect(c.read(dmDragProvider), isNotNull);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(c.read(dmDragProvider), isNull);
    });

    testWidgets('a shaky click on a chat still opens it', (tester) async {
      await pump(tester);
      await showHome(tester);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('room_tile_$_dm'))),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(3, 2));
      await tester.pump();
      expect(c.read(dmDragProvider), isNull);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(c.read(selectedRoomIdProvider), _dm);
    });

    testWidgets('a cancelled drag out of a zone keeps the pin', (tester) async {
      await pump(
        tester,
        values: {
          'pinned_dms_top_v1:@me:example.org': [_dm],
        },
      );
      await showHome(tester);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('top_dm_$_dm'))),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(20, 0));
      await gesture.moveTo(const Offset(900, 500));
      await tester.pumpAndSettle();
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(c.read(dmDragProvider), isNull);
      expect(c.read(pinnedTopDmsProvider), [_dm]);
    });

    testWidgets('the drag follows the pointer that picked the chat up', (
      tester,
    ) async {
      await pump(tester);
      await showHome(tester);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final row = tester.getCenter(find.byKey(const Key('room_tile_$_dm')));
      final mouse = await tester.startGesture(
        row,
        kind: PointerDeviceKind.mouse,
      );
      // A finger lands on the same row before the mouse moves.
      final finger = await tester.startGesture(row + const Offset(30, 0));
      await mouse.moveBy(const Offset(20, 0));
      await tester.pumpAndSettle();
      expect(c.read(dmDragProvider), isNotNull);
      await finger.up();
      await tester.pumpAndSettle();
      expect(c.read(dmDragProvider), isNotNull);
      await mouse.moveTo(const Offset(900, 500));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(c.read(dmDragProvider), isNull);
    });

    testWidgets('a finger swipe on a chat does not pick it up', (tester) async {
      await pump(tester);
      await showHome(tester);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('room_tile_$_dm'))),
      );
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(c.read(dmDragProvider), isNull);
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('narrow windows pin nothing', (tester) async {
      await pump(tester, size: const Size(800, 900));
      expect(find.byKey(const Key('floating_shell_portrait')), findsOneWidget);
    });

    testWidgets('Information-rich gives the account its own card', (
      tester,
    ) async {
      await pump(tester, layout: AppLayout.informationRich);
      expect(find.byKey(const Key('user_card')), findsOneWidget);
      // Nobody followed, no calls: no empty fill cards.
      expect(find.byKey(const Key('fill_live_now')), findsNothing);
      expect(find.byKey(const Key('fill_for_you')), findsNothing);
    });
  });

  group('card widths', () {
    test('the conversation keeps its minimum, the side card gives first', () {
      final (room, side) = cardWidths(
        window: 1200,
        room: 480,
        side: 600,
        dockReserve: 0,
        sideBeside: true,
        portrait: false,
      );
      // Only as much as the conversation needs, from the side card.
      expect(room, 480);
      expect(side, 336);
      expect(
        1200 - kCardMargin - room - side - kCardMargin,
        greaterThanOrEqualTo(kMinChatWidthWhenDragging - 0.001),
      );
    });

    test('a wide window keeps what was dragged', () {
      expect(
        cardWidths(
          window: 2000,
          room: 400,
          side: 500,
          dockReserve: 76,
          sideBeside: true,
          portrait: false,
        ),
        (400.0, 500.0),
      );
    });
  });
}
