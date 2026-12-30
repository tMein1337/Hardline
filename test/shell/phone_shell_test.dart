// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/backgrounds/chat_background.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/features/phone/phone_chat.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/phone/phone_message.dart';
import 'package:hardline/features/phone/phone_shell.dart';
import 'package:hardline/features/shell/floating/dock_entries_provider.dart';
import 'package:hardline/features/shell/floating/floating_card.dart';
import 'package:hardline/features/shell/floating/pinned_dms.dart';
import 'package:hardline/features/shell/floating/space_order.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/shell/floating/side_card.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/features/spaces/widgets/space_picture.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/color_slots.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _space = '!space:example.org';
const _inSpace = '!inspace:example.org';
const _loose = '!loose:example.org';

void main() {
  late FakeMatrixClient client;

  setUp(() {
    debugPhoneLayoutEverywhere = true;
    client = FakeMatrixClient();
    client.addRoom(_space, name: 'Games', space: true);
    client.addRoom(_inSpace, name: 'Lobby');
    client.child(_space, _inSpace);
    client.addRoom(_loose, name: 'Loose ends');
  });

  tearDown(() => debugPhoneLayoutEverywhere = false);

  Future<void> pumpApp(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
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
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));

  group('phone layout', () {
    testWidgets('is only for narrow windows', (tester) async {
      late bool narrow;
      await pumpApp(
        tester,
        Builder(
          builder: (context) {
            narrow = isPhoneLayout(context);
            return const SizedBox();
          },
        ),
      );
      expect(narrow, isTrue);
      await pumpApp(
        tester,
        Builder(
          builder: (context) {
            narrow = isPhoneLayout(context);
            return const SizedBox();
          },
        ),
        size: const Size(800, 600),
      );
      expect(narrow, isFalse);
    });

    testWidgets('opens on Chats, and the tabs switch pages', (tester) async {
      await pumpApp(tester, const PhoneShell());
      containerOf(
        tester,
      ).read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('phone_chats')), findsOneWidget);
      expect(find.text('Loose ends'), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone_tab_you')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('phone_you')), findsOneWidget);
      expect(find.byKey(const Key('phone_sign_out')), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone_tab_home')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_view')), findsOneWidget);
    });

    testWidgets('every tab is at least a finger wide and tall', (tester) async {
      await pumpApp(tester, const PhoneShell());
      for (final tab in PhoneTab.values) {
        final size = tester.getSize(find.byKey(Key('phone_tab_${tab.name}')));
        expect(size.width, greaterThanOrEqualTo(kPhoneTouchTarget));
        expect(size.height, greaterThanOrEqualTo(kPhoneTouchTarget));
      }
    });

    testWidgets('a chat pinned to the dock is in the spaces sheet', (
      tester,
    ) async {
      const dm = '!dm:example.org';
      const friend = '@friend:example.org';
      client.addRoom(dm, members: [friend]);
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          friend: [dm],
        },
      );
      client.getRoomById(dm)!.roomAccountData['m.marked_unread'] = BasicEvent(
        type: 'm.marked_unread',
        content: {'unread': true},
      );
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      await c.read(pinnedDmsProvider.notifier).toggle(dm);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      final cell = find.byKey(const Key('phone_pinned_dm_$dm'));
      expect(cell, findsOneWidget);
      // Marked unread by hand: a dot, there is nothing to count.
      final dot = find.descendant(
        of: cell,
        matching: find.byKey(const Key('avatar_marked_unread_$dm')),
      );
      expect(dot, findsOneWidget);
      // Holding it opens the person, as on the rest of the avatar.
      await tester.longPress(dot);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('person_menu_profile')), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('person_menu_profile')), findsNothing);
      await tester.tap(cell);
      await tester.pumpAndSettle();
      expect(c.read(selectedRoomIdProvider), dm);
    });

    testWidgets('a room stands among the spaces and is dragged there', (
      tester,
    ) async {
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      await c.read(pinnedDmsProvider.notifier).toggle(_loose);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      final cell = find.byKey(const Key('phone_pinned_dm_$_loose'));
      final finger = await tester.startGesture(tester.getCenter(cell));
      await tester.pump(const Duration(seconds: 1));
      await finger.moveTo(
        tester.getCenter(find.byKey(const Key('phone_space_$_space'))),
      );
      await tester.pumpAndSettle();
      await finger.up();
      await tester.pumpAndSettle();
      expect(c.read(pinnedDmsProvider), isEmpty);
      expect(c.read(spaceOrderProvider), [kOtherRoomsId, _space, _loose]);

      await tester.tap(cell);
      await tester.pumpAndSettle();
      expect(c.read(selectedSpaceIdProvider), kOtherRoomsId);
      expect(c.read(selectedRoomIdProvider), _loose);
    });

    testWidgets('spaces are held and dragged to another place', (tester) async {
      const second = '!second:example.org';
      client.addRoom(second, name: 'Uni', space: true);
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      List<String> drawn() => [
        for (final entry in c.read(dockEntriesProvider).items) entry.id,
      ];
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      expect(drawn(), [kHomeSpaceId, kOtherRoomsId, _space, second]);
      Finder cell(String id) => find.byKey(Key('phone_space_$id'));

      Future<void> drag(String id, Offset to) async {
        final finger = await tester.startGesture(tester.getCenter(cell(id)));
        await tester.pump(const Duration(seconds: 1));
        await finger.moveTo(to);
        await tester.pumpAndSettle();
        await finger.up();
        await tester.pumpAndSettle();
      }

      await drag(kOtherRoomsId, tester.getCenter(cell(second)));
      expect(drawn(), [kHomeSpaceId, _space, second, kOtherRoomsId]);
      expect(find.byKey(const Key('phone_spaces')), findsOneWidget);

      // Among what is pinned it is pinned too, behind it no longer.
      await c.read(pinnedDmsProvider.notifier).toggle(_space);
      await tester.pumpAndSettle();
      await drag(kOtherRoomsId, tester.getCenter(cell(_space)));
      expect(c.read(pinnedDmsProvider), [kOtherRoomsId, _space]);
      await drag(kOtherRoomsId, tester.getCenter(cell(second)));
      expect(c.read(pinnedDmsProvider), [_space]);
      expect(drawn(), [kHomeSpaceId, _space, second, kOtherRoomsId]);

      // Off the sheet nothing happens.
      await drag(_space, const Offset(200, 20));
      expect(c.read(pinnedDmsProvider), [_space]);
    });

    testWidgets('a space held in place opens its menu', (tester) async {
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      await tester.longPress(
        find.byKey(const Key('phone_space_$kOtherRoomsId')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin to the dock'));
      await tester.pumpAndSettle();
      expect(c.read(pinnedDmsProvider), [kOtherRoomsId]);

      await tester.longPress(find.byKey(const Key('phone_space_$_space')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('room_menu_leave')), findsOneWidget);
    });

    testWidgets('a space held in place after a drag keeps the order', (
      tester,
    ) async {
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      await c.read(pinnedDmsProvider.notifier).toggle(_space);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('phone_space_$_space'))),
      );
      await tester.pump(const Duration(seconds: 1));
      await finger.moveTo(const Offset(200, 20));
      await tester.pumpAndSettle();
      await finger.up();
      await tester.pumpAndSettle();
      await tester.longPress(
        find.byKey(const Key('phone_space_$kOtherRoomsId')),
      );
      await tester.pumpAndSettle();
      expect(c.read(spaceOrderProvider), isEmpty);
    });

    testWidgets('a second finger does not disturb a drag', (tester) async {
      const ids = ['!s1:example.org', '!s2:example.org', '!s3:example.org'];
      for (final id in ids) {
        client.addRoom(id, name: id, space: true);
      }
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      Offset at(String id) =>
          tester.getCenter(find.byKey(Key('phone_space_$id')));
      final finger = await tester.startGesture(at(ids[0]));
      await tester.pump(const Duration(seconds: 1));
      await finger.moveTo(at(ids[1]));
      await tester.pumpAndSettle();
      // The one under the finger is written as in the grid.
      final initials = tester.widget<RichText>(
        find
            .descendant(
              of: find.byType(SpacePicture).last,
              matching: find.byType(RichText),
            )
            .first,
      );
      expect(initials.text.style?.decoration, isNot(TextDecoration.underline));
      final second = await tester.startGesture(at(ids[2]));
      await tester.pump(const Duration(seconds: 1));
      await finger.up();
      await tester.pumpAndSettle();
      await second.up();
      await tester.pumpAndSettle();
      expect(c.read(spaceOrderProvider), [
        kOtherRoomsId,
        _space,
        ids[1],
        ids[0],
        ids[2],
      ]);
      expect(find.byKey(const Key('room_menu_leave')), findsNothing);
    });

    testWidgets('a space keeps its subspaces while it is dragged', (
      tester,
    ) async {
      const ids = ['!s1:example.org', '!s2:example.org', '!s3:example.org'];
      for (final id in ids) {
        client.addRoom(id, name: id, space: true);
      }
      for (final id in ['!in1:example.org', '!in2:example.org']) {
        client.addRoom(id, name: id, space: true);
        client.child(ids[0], id);
      }
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      c.read(selectedSpaceIdProvider.notifier).select(ids[0]);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      Offset at(String id) =>
          tester.getCenter(find.byKey(Key('phone_space_$id')));

      final inside = at('!in1:example.org');
      final finger = await tester.startGesture(at(ids[0]));
      await tester.pump(const Duration(seconds: 1));
      await finger.moveBy(const Offset(19, 0));
      await tester.pumpAndSettle();
      expect(at('!in1:example.org'), inside);
      await finger.moveTo(at(ids[1]));
      await tester.pumpAndSettle();
      await finger.up();
      await tester.pumpAndSettle();
      expect(c.read(spaceOrderProvider), [
        kOtherRoomsId,
        _space,
        ids[1],
        ids[0],
        ids[2],
      ]);
    });

    testWidgets('a mouse drags a space, not the sheet', (tester) async {
      const second = '!second:example.org';
      client.addRoom(second, name: 'Uni', space: true);
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      final sheet = tester.getTopLeft(find.byKey(const Key('phone_spaces')));
      Finder cell(String id) => find.byKey(Key('phone_space_$id'));
      final gesture = await tester.startGesture(
        tester.getCenter(cell(kOtherRoomsId)),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 4));
      }
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const Key('phone_spaces'))), sheet);
      await gesture.moveTo(tester.getCenter(cell(second)));
      await tester.pumpAndSettle();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(c.read(spaceOrderProvider), [_space, second, kOtherRoomsId]);
    });

    testWidgets('a pin that goes during a drag unpins no other', (
      tester,
    ) async {
      const ids = ['!d1:example.org', '!d2:example.org', '!d3:example.org'];
      for (final id in ids) {
        client.addRoom(id, members: ['@$id']);
      }
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          for (final id in ids) '@$id': [id],
        },
      );
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      final pins = c.read(pinnedDmsProvider.notifier);
      for (final id in ids) {
        await pins.toggle(id);
      }
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      Offset at(String id) =>
          tester.getCenter(find.byKey(Key('phone_pinned_dm_$id')));
      final to = at(ids[2]);
      final finger = await tester.startGesture(at(ids[0]));
      await tester.pump(const Duration(seconds: 1));
      await finger.moveTo(to);
      await tester.pumpAndSettle();
      await pins.unpin(ids[2]);
      await tester.pumpAndSettle();
      await finger.up();
      await tester.pumpAndSettle();
      // The finger is over the spaces by then.
      expect(c.read(pinnedDmsProvider), [ids[1]]);
      expect(c.read(spaceOrderProvider), contains(ids[0]));
    });

    testWidgets('a click on a pinned chat may slip', (tester) async {
      const dm = '!dm:example.org';
      client.addRoom(dm, members: ['@friend:example.org']);
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          '@friend:example.org': [dm],
        },
      );
      await pumpApp(tester, const PhoneShell());
      final c = containerOf(tester);
      await c.read(pinnedDmsProvider.notifier).toggle(dm);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('phone_pinned_dm_$dm'))),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(8, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(c.read(selectedRoomIdProvider), dm);
    });

    testWidgets('a right-click on a space opens its menu', (tester) async {
      await pumpApp(tester, const PhoneShell());
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      await tester.pump();
      final cell = find.byKey(const Key('phone_space_$_space'));
      expect(
        tester
            .getSemantics(cell)
            .getSemanticsData()
            .hasAction(SemanticsAction.longPress),
        isTrue,
      );
      semantics.dispose();
      await tester.tap(cell, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('room_menu_leave')), findsOneWidget);
    });

    testWidgets('the space name opens the spaces as a sheet', (tester) async {
      await pumpApp(tester, const PhoneShell());
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('phone_spaces')), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone_space_$_space')));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(containerOf(tester).read(selectedSpaceIdProvider), _space);
      expect(find.text('Lobby'), findsOneWidget);
    });

    testWidgets('a space has an Overview page, Home has none', (tester) async {
      await pumpApp(tester, const PhoneShell());
      expect(find.byKey(const Key('phone_space_overview')), findsNothing);
      containerOf(tester).read(selectedSpaceIdProvider.notifier).select(_space);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('phone_space_overview')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('space_overview')), findsOneWidget);
      await tester.tap(find.byKey(const Key('phone_space_overview_back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('space_overview')), findsNothing);
    });

    testWidgets('the overview page goes when another space is picked', (
      tester,
    ) async {
      await pumpApp(tester, const PhoneShell());
      final spaces = containerOf(tester).read(selectedSpaceIdProvider.notifier);
      spaces.select(_space);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('phone_space_overview')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('space_overview')), findsOneWidget);
      spaces.select(kHomeSpaceId);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('space_overview')), findsNothing);
    });

    testWidgets('a subspace is named in the Chats header', (tester) async {
      client.addRoom('!sub:example.org', name: 'Raids', space: true);
      client.child(_space, '!sub:example.org');
      await pumpApp(tester, const PhoneShell());
      containerOf(
        tester,
      ).read(selectedSpaceIdProvider.notifier).select('!sub:example.org');
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('phone_space_name')),
          matching: find.text('Raids'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('picking a space opens its list, not its last chat', (
      tester,
    ) async {
      await pumpApp(tester, const PhoneShell());
      final container = containerOf(tester);
      container
          .read(selectedRoomIdsProvider.notifier)
          .select(spaceId: _space, roomId: _inSpace);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('phone_space_$_space')));
      await tester.pumpAndSettle();
      expect(container.read(selectedRoomIdProvider), isNull);
    });

    testWidgets('holding a room opens its menu as a sheet, without '
        '"Open beside"', (tester) async {
      await pumpApp(tester, const PhoneShell());
      containerOf(
        tester,
      ).read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Loose ends'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byKey(const Key('room_menu_favourite')), findsOneWidget);
      expect(find.byKey(const Key('room_menu_open_beside')), findsNothing);
    });

    testWidgets('a context card is a sheet with rows a finger can hit', (
      tester,
    ) async {
      var tapped = false;
      await pumpApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showContextCard<void>(
              context,
              builder: (_) => ContextMenuCard(
                actions: [
                  CardAction(
                    key: const Key('only_action'),
                    label: 'Do it',
                    onTap: () => tapped = true,
                  ),
                ],
              ),
            ),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('only_action'))).height,
        greaterThanOrEqualTo(kPhoneTouchTarget),
      );
      await tester.tap(find.byKey(const Key('only_action')));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
      expect(find.byType(BottomSheet), findsNothing);
    });
  });

  test('a shell that replaces another keeps the phone layout on', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final active = c.read(phoneLayoutActiveProvider.notifier);
    active.enter();
    active.enter();
    active.leave();
    expect(c.read(phoneLayoutActiveProvider), isTrue);
    active.leave();
    expect(c.read(phoneLayoutActiveProvider), isFalse);
  });

  testWidgets('the members sheet opens on the members and keeps its tab to '
      'itself', (tester) async {
    await pumpApp(tester, const SideCard(inSheet: true));
    final c = containerOf(tester);
    c
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _loose);
    c.read(shellPrefsProvider.notifier).showTab(SideTab.media);
    await tester.pumpAndSettle();
    expect(find.byType(RoomMembersList), findsOneWidget);
    await tester.tap(find.byKey(const Key('side_tab_1_threads')));
    await tester.pumpAndSettle();
    expect(find.byType(RoomMembersList), findsNothing);
    expect(c.read(shellPrefsProvider).sideTab, SideTab.media);
  });

  testWidgets('a chat opened again while it slides away opens cleanly', (
    tester,
  ) async {
    await pumpApp(tester, const PhoneShell());
    final selection = containerOf(
      tester,
    ).read(selectedRoomIdsProvider.notifier);
    selection.select(spaceId: kHomeSpaceId, roomId: _loose);
    await tester.pumpAndSettle();
    selection.clear(kHomeSpaceId);
    await tester.pump(const Duration(milliseconds: 50));
    selection.select(spaceId: kHomeSpaceId, roomId: _loose);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(PhoneChatPage), findsOneWidget);
  });

  testWidgets('an open chat keeps the tabs under it from being drawn, once it '
      'covers them', (tester) async {
    await pumpApp(tester, const PhoneShell());
    final rooms = containerOf(tester).read(selectedRoomIdsProvider.notifier);
    final tabs = find.byKey(const Key('phone_tabs'));
    expect(tabs, findsOneWidget);

    rooms.select(spaceId: kHomeSpaceId, roomId: _loose);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tabs, findsOneWidget, reason: 'still seen beside the chat');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('phone_chat')), findsOneWidget);
    expect(tabs, findsNothing);
    expect(find.byKey(const Key('phone_tabs'), skipOffstage: false), findsOne);

    // Straight to another chat: the tabs show between the two.
    rooms.select(spaceId: kHomeSpaceId, roomId: _inSpace);
    await tester.pump();
    expect(tabs, findsOneWidget);
    await tester.pumpAndSettle();
    expect(tabs, findsNothing);

    rooms.clear(kHomeSpaceId);
    await tester.pump();
    expect(tabs, findsOneWidget, reason: 'seen as soon as the chat moves');
    await tester.pumpAndSettle();
    expect(tabs, findsOneWidget);
    expect(find.byKey(const Key('phone_chat')), findsNothing);
  });

  testWidgets('the cards are blurred only if asked to, and only over what '
      'blurring changes', (tester) async {
    await pumpApp(tester, const PhoneShell());
    final c = containerOf(tester);
    final backgrounds = c.read(chatBackgroundsProvider.notifier);
    final blur = find.byWidgetPredicate(
      (widget) => widget is BackdropFilter && widget.enabled,
    );
    Color fillOf(Key card) {
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.descendant(
                of: find.byKey(card),
                matching: find.byType(ClipPath),
              ),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return (box.decoration as ShapeDecoration).color!;
    }

    backgrounds.choose(null, ChatBackdrop.dots);
    await tester.pumpAndSettle();
    expect(blur, findsNothing);
    expect(fillOf(const Key('phone_tab_bar')).a, 1);

    await c
        .read(shellPrefsProvider.notifier)
        .update((p) => p.copyWith(phoneBlur: true));
    await tester.pumpAndSettle();
    expect(blur, findsNWidgets(2));
    expect(fillOf(const Key('phone_tab_bar')).a, lessThan(1));

    backgrounds.choose(null, ChatBackdrop.aurora);
    await tester.pumpAndSettle();
    expect(blur, findsNothing);
    expect(fillOf(const Key('phone_tab_bar')).a, lessThan(1));
  });

  testWidgets('a card left without its blur is opaque, even where the theme '
      'has a see-through card colour', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final field = TextEditingController();
    addTearDown(field.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(
            AppPalette(
              slots: {
                ...AppPalettes.dark.slots,
                ColorSlot.cardSurface: const Color(0xCC1E1E21),
              },
              avatarPalette: AppPalettes.dark.avatarPalette,
            ),
            AppMetrics.standard,
          ),
          home: Scaffold(
            body: FloatingCard(child: TextField(controller: field)),
          ),
        ),
      ),
    );
    BackdropFilter blur() => tester.widget(find.byType(BackdropFilter));
    expect(blur().enabled, isFalse);
    final fill = (blur().child! as DecoratedBox).decoration as ShapeDecoration;
    expect(fill.color!.a, 1);

    // Turned on its side the phone is wide enough for the desktop layout,
    // which has the blur. What is in the card stays as it was.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.testTextInput.hasAnyClients, isTrue);
    final before = tester.state(find.byType(EditableText));
    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    expect(blur().enabled, isTrue);
    expect(tester.state(find.byType(EditableText)), same(before));
    expect(tester.testTextInput.hasAnyClients, isTrue);
  });

  testWidgets('the emoji list stays below the header above a keyboard', (
    tester,
  ) async {
    await pumpApp(tester, const PhoneShell());
    containerOf(tester)
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _loose);
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 494);
    await tester.pump();
    final field = find.descendant(
      of: find.byKey(const Key('composer_field')),
      matching: find.byType(EditableText),
    );
    await tester.showKeyboard(field);
    tester.testTextInput.enterText('one\ntwo\nthree\n:sm');
    // The header and the composer are measured, then laid out around.
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }

    // An overflow fails the test by itself.
    expect(
      tester.getRect(find.byKey(const Key('composer_suggestions'))).top,
      greaterThanOrEqualTo(
        tester.getRect(find.byKey(const Key('chat_header_card'))).bottom,
      ),
    );
    expect(tester.getRect(field).bottom, lessThan(844 - 494));
  });

  testWidgets('a chat whose room is gone still has a way back', (tester) async {
    await pumpApp(tester, const PhoneChatPage(roomId: '!gone:example.org'));
    final c = containerOf(tester);
    c
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: '!gone:example.org');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('phone_chat_back')));
    await tester.pumpAndSettle();
    expect(c.read(selectedRoomIdProvider), isNull);
  });

  test('a split left from a wider window is not on screen on a phone', () {
    final c = ProviderContainer(
      overrides: [clientProvider.overrideWithValue(client)],
    );
    addTearDown(c.dispose);
    c
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _loose);
    c.read(splitViewProvider.notifier).openBeside(_inSpace);
    expect(c.read(visibleRoomIdsProvider), {_loose, _inSpace});
    c.read(phoneLayoutActiveProvider.notifier).enter();
    expect(c.read(visibleRoomIdsProvider), {_loose});
    expect(c.read(activeRoomIdProvider), _loose);
  });

  group('a message on a phone', () {
    late Room room;
    late Event message;

    setUp(() {
      room = client.getRoomById(_loose)!;
      message = Event(
        content: {'msgtype': MessageTypes.Text, 'body': 'hello'},
        type: EventTypes.Message,
        eventId: r'$1',
        senderId: '@friend:example.org',
        originServerTs: DateTime(2026),
        room: room,
      );
    });

    Widget tile() => PhoneMessageGestures(
      original: message,
      shown: message,
      reactions: const [],
      child: const SizedBox(width: 390, height: 60, child: Text('hello')),
    );

    testWidgets('swiped far enough to the right, is answered', (tester) async {
      await pumpApp(tester, Center(child: tile()));
      await tester.drag(find.text('hello'), const Offset(90, 0));
      await tester.pumpAndSettle();
      final target = containerOf(tester).read(composerTargetProvider(_loose));
      expect(target?.event.eventId, r'$1');
    });

    testWidgets('a short swipe does nothing', (tester) async {
      await pumpApp(tester, Center(child: tile()));
      await tester.drag(find.text('hello'), const Offset(30, 0));
      await tester.pumpAndSettle();
      expect(containerOf(tester).read(composerTargetProvider(_loose)), isNull);
    });

    testWidgets('held down, opens the sheet with reactions and Reply', (
      tester,
    ) async {
      await pumpApp(tester, Center(child: tile()));
      await tester.longPress(find.text('hello'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('message_sheet')), findsOneWidget);
      for (final key in kQuickReactions) {
        expect(find.byKey(Key('message_sheet_react_$key')), findsOneWidget);
      }
      expect(find.byKey(const Key('message_sheet_report')), findsOneWidget);

      await tester.tap(find.byKey(const Key('message_sheet_reply')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('message_sheet')), findsNothing);
      final target = containerOf(tester).read(composerTargetProvider(_loose));
      expect(target?.event.eventId, r'$1');
    });
  });
}
