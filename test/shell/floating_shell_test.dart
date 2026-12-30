// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/theme/app_theme_state.dart';
import 'package:hardline/core/matrix/group_chats.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/people/starting_chats.dart';
import 'package:hardline/features/chat/message_drafts.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/features/chat/attachments/attachment_limits.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/composer_focus.dart';
import 'package:hardline/features/chat/widgets/composer_card.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/jump_answer.dart';
import 'package:hardline/features/chat/widgets/message_composer.dart';
import 'package:hardline/features/chat/widgets/empty_chat_view.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/core/util/snapshot_list.dart';
import 'package:hardline/features/rooms/room_list_item.dart';
import 'package:hardline/features/common/hoverable.dart';
import 'package:hardline/features/common/unread_badge.dart';
import 'package:hardline/features/shell/app_shortcuts.dart';
import 'package:hardline/features/shell/floating/dock_entries_provider.dart';
import 'package:hardline/features/shell/floating/dock_button.dart';
import 'package:hardline/features/shell/floating/floating_card.dart';
import 'package:hardline/features/shell/floating/pin_zones.dart';
import 'package:hardline/features/shell/floating/floating_shell.dart';
import 'package:hardline/features/shell/floating/dm_drag.dart';
import 'package:hardline/features/shell/floating/pinned_dms.dart';
import 'package:hardline/features/shell/floating/room_card.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/shell/floating/side_card.dart';
import 'package:hardline/features/shell/floating/space_dock.dart';
import 'package:hardline/features/shell/floating/space_order.dart';
import 'package:hardline/features/shell/room_navigation.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/features/shell/window_return.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/features/shell/floating/fill_cards.dart';
import 'package:hardline/features/shell/floating/first_start_tour.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/speaking_participants.dart';
import 'package:hardline/features/voice/livekit_token_service.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/features/voice/voice_prefs_controller.dart';
import 'package:hardline/features/voice/voice_participants_provider.dart';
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

class _Call extends ChangeNotifier implements LiveKitCallController {
  @override
  CallStatus get status => CallStatus.connected;

  @override
  bool get isInCall => true;

  @override
  String? get roomId => _loose;

  @override
  bool isInCallFor(String roomId) => roomId == _loose;

  @override
  String? get error => null;

  @override
  String? get errorDetail => null;

  @override
  bool get micMuted => false;

  @override
  bool get deafened => false;

  @override
  bool get micBlocked => false;

  @override
  bool get showMicBlocked => false;

  @override
  bool get cameraOn => false;

  @override
  bool get screenSharing => false;

  @override
  List<LocalShare> get shares => const [];

  @override
  final speaking = ValueNotifier(const SpeakingParticipants.silent());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A call controller that only notes which rooms it was told to join.
class _JoinLog extends LiveKitCallController {
  _JoinLog(FakeMatrixClient client, Ref ref)
    : super(
        client: client,
        tokenService: LiveKitTokenService(client: client),
        readPrefs: () => ref.read(voicePrefsProvider),
      );

  final joined = <String>[];

  @override
  Future<void> join(String matrixRoomId) async => joined.add(matrixRoomId);
}

/// Makes a new direct chat only when the test says so.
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
        sideSplit: 0.4,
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
        'sideSplit': 7,
      });
      expect(prefs.dockAutoHide, isTrue);
      expect(prefs.portraitBelow, kPortraitRange.$2);
      expect(prefs.sideTab, SideTab.members);
      expect(prefs.fillHeight, isNull);
      expect(prefs.sideSplit, 1);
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
      expect(c.read(dockChatsProvider).items, isEmpty);
      await c.read(pinnedDmsProvider.notifier).toggle(_dm);
      expect(c.read(dockChatsProvider).items.map((r) => r.id), [_dm]);
      await c.read(pinnedDmsProvider.notifier).toggle(_dm);
      expect(c.read(dockChatsProvider).items, isEmpty);
    });

    test('any chat can stand among the spaces, or be pinned', () async {
      final c = await container();
      final order = c.read(spaceOrderProvider.notifier);
      List<String> list() =>
          c.read(dockListProvider).items.map((item) => item.id).toList();
      const shown = [kOtherRoomsId, _space];
      final docked = c.read(dockedChatsProvider.notifier);
      await order.placeBefore(_inSpace, _space, shown: shown);
      expect(list(), shown, reason: 'only a place, not in the dock');
      await docked.add(_inSpace);
      // From another computer, whose order did not come along.
      await docked.add(_dm);
      expect(list(), [kOtherRoomsId, _inSpace, _space, _dm]);
      // They are no places to go to.
      expect(c.read(dockEntriesProvider).items.map((e) => e.id), [
        kHomeSpaceId,
        ...shown,
      ]);

      // Pinned it keeps its place, as a space does.
      await c.read(pinnedDmsProvider.notifier).toggle(_inSpace);
      expect(list(), [kOtherRoomsId, _space, _dm]);
      expect(c.read(dockPinsProvider).items.map((p) => p.id), [_inSpace]);
      await c.read(pinnedDmsProvider.notifier).toggle(_inSpace);
      expect(list(), [kOtherRoomsId, _inSpace, _space, _dm]);

      await docked.remove(_inSpace);
      expect(list(), [kOtherRoomsId, _space, _dm]);
      expect(c.read(spaceOrderProvider), isNot(contains(_inSpace)));
      // One that was left is not shown.
      client.getRoomById(_dm)!.membership = Membership.leave;
      client.synced();
      await c.pump();
      expect(list(), [kOtherRoomsId, _space]);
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
      expect(c.read(dockChatsProvider).items, isEmpty);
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
      LiveKitCallController? call,
      List<Room> live = const [],
      double textScale = kDefaultTextScale,
      Future<int?>? uploadLimit,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(values);
      final prefs = await SharedPreferences.getInstance();
      final theme = buildThemeData(
        AppPalettes.dark,
        AppMetrics.standard,
        textScale: textScale,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
            if (uploadLimit != null)
              maxUploadSizeProvider.overrideWith((_) => uploadLimit),
            callControllerProvider.overrideWith((ref) {
              if (call != null) return call;
              final log = _JoinLog(client, ref);
              ref.onDispose(log.dispose);
              return log;
            }),
            if (live.isNotEmpty)
              liveCallRoomsProvider.overrideWithValue(
                ListSnapshot([
                  for (final room in live) RoomListItem.from(room),
                ]),
              ),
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

    testWidgets('a pinned dock ends with the room card in Information-rich', (
      tester,
    ) async {
      await pump(
        tester,
        layout: AppLayout.informationRich,
        values: {
          'shell_prefs_v1': jsonEncode({'dockAutoHide': false}),
        },
      );
      final dock = tester.getRect(find.byType(SpaceDock));
      final room = tester.getRect(find.byType(RoomCard));
      expect(dock.top, room.top);
      expect(dock.bottom, room.bottom);
      expect(dock.bottom, lessThan(900 - 2 * kCardMargin));
    });

    testWidgets('a group chat has its members under its name', (tester) async {
      const group = '!group:example.org';
      client.addRoom(group, name: 'Raid night', members: [_friend, '@b:x']);
      client.state(group, kGroupChatType, {...kGroupChatContent});
      await pump(tester, textScale: 1.5);
      ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      ).read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      await tester.pump();
      final row = find.byKey(const Key('room_tile_$group'));
      expect(
        find.descendant(of: row, matching: find.text('3 members')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    group('two side cards', () {
      final edge = find.byKey(const Key('side_split_edge'));
      double top(WidgetTester tester) =>
          tester.getSize(find.byType(SideCard).first).height;
      double second(WidgetTester tester) =>
          tester.getSize(find.byType(SideCard).last).height;
      Future<void> open(
        WidgetTester tester, {
        Size size = const Size(1440, 900),
        bool drag = true,
      }) => pump(
        tester,
        size: size,
        layout: AppLayout.informationRich,
        values: {
          'shell_prefs_v1': jsonEncode({
            'sideCardOpen': true,
            'dragFillEdge': drag,
          }),
        },
      );
      Future<void> dragBy(WidgetTester tester, double dy) async {
        await tester.drag(edge, Offset(0, dy), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
      }

      testWidgets('share the height by dragging the gap', (tester) async {
        await open(tester);
        final before = top(tester);
        expect(before / (before + second(tester)), closeTo(0.6, 0.001));

        await dragBy(tester, -150);
        expect(top(tester), closeTo(before - 150, 0.5));
        final saved = ProviderScope.containerOf(
          tester.element(find.byType(FloatingShell)),
        ).read(prefsProvider).getString('shell_prefs_v1')!;
        expect((jsonDecode(saved) as Map)['sideSplit'], lessThan(0.6));

        // Neither gets shorter than its minimum.
        await dragBy(tester, -900);
        expect(top(tester), closeTo(kMinSideCardHeight, 0.5));
        await dragBy(tester, 900);
        expect(second(tester), closeTo(kMinSideCardHeight, 0.5));

        await tester.tap(edge);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(edge);
        await tester.pumpAndSettle();
        expect(top(tester), closeTo(before, 0.5));
      });

      testWidgets('stay as they are with dragging off', (tester) async {
        await open(tester, drag: false);
        final before = top(tester);
        await dragBy(tester, -150);
        expect(top(tester), before);
      });

      testWidgets('fit every tab at their shortest', (tester) async {
        await open(tester);
        await dragBy(tester, -900);
        for (final tab in SideTab.shown) {
          await tester.tap(find.byKey(Key('side_tab_1_${tab.name}')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: tab.name);
          expect(top(tester), closeTo(kMinSideCardHeight, 0.5));
        }
      });

      testWidgets('keep what was dragged where nothing can be', (tester) async {
        await open(tester, size: const Size(1440, 340));
        await dragBy(tester, -60);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(FloatingShell)),
        );
        expect(container.read(shellPrefsProvider).sideSplit, kDefaultSideSplit);
      });

      test('share a height too short for both', () {
        double top(double space) =>
            sideCardTopHeight(space: space, split: 0.9, least: 160);
        expect(top(200), 100);
        expect(top(0), 0);
        expect(top(1000), 840);
      });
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

    group('Ctrl+K leaves the caret in the composer', () {
      Finder field(String roomId) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is MessageComposer && w.roomId == roomId,
        ),
        matching: find.byType(EditableText),
      );

      bool caretIn(WidgetTester tester, String roomId) =>
          tester.widget<EditableText>(field(roomId)).focusNode.hasPrimaryFocus;

      Future<ProviderContainer> start(WidgetTester tester) async {
        await pump(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(FloatingShell)),
        );
        openRoomIn(container, _loose);
        await tester.pumpAndSettle();
        return container;
      }

      Future<void> pick(
        WidgetTester tester,
        String text, {
        bool control = false,
      }) async {
        await chord(tester, LogicalKeyboardKey.keyK, control: true);
        await tester.enterText(find.byKey(const Key('search_input')), text);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        await chord(tester, LogicalKeyboardKey.enter, control: control);
        expect(find.byKey(const Key('search_card')), findsNothing);
      }

      testWidgets('of another room', (tester) async {
        final container = await start(tester);
        expect(caretIn(tester, _loose), isFalse);
        await pick(tester, 'Lobby');
        expect(container.read(selectedRoomIdProvider), _inSpace);
        expect(caretIn(tester, _inSpace), isTrue);
        expect(container.read(composerFocusProvider), isNull);
        // And on from there, with the caret in a composer before.
        await pick(tester, 'Loose');
        expect(caretIn(tester, _loose), isTrue);
      });

      testWidgets('of the room that is open', (tester) async {
        await start(tester);
        await pick(tester, 'Loose');
        expect(caretIn(tester, _loose), isTrue);
      });

      testWidgets('of a person', (tester) async {
        client.member(_dm, _friend, displayName: 'Frieda');
        final container = await start(tester);
        await pick(tester, 'Frieda');
        expect(container.read(selectedRoomIdProvider), _dm);
        expect(caretIn(tester, _dm), isTrue);
      });

      testWidgets('of either of two chats side by side', (tester) async {
        final container = await start(tester);
        await pick(tester, 'Lobby', control: true);
        expect(container.read(splitViewProvider).roomId, _inSpace);
        expect(caretIn(tester, _inSpace), isTrue);
        await pick(tester, 'Loose');
        expect(caretIn(tester, _loose), isTrue);
        await pick(tester, 'Lobby');
        expect(caretIn(tester, _inSpace), isTrue);
      });

      testWidgets('without new lines from an Enter held on', (tester) async {
        await start(tester);
        await chord(tester, LogicalKeyboardKey.keyK, control: true);
        await tester.enterText(find.byKey(const Key('search_input')), 'Lobby');
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(caretIn(tester, _inSpace), isTrue);
        expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter), true);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      });

      for (final elsewhere in [false, true]) {
        testWidgets(
          'of a new direct chat${elsewhere ? ', but not from another' : ''}',
          (tester) async {
            const newcomer = '@nora:example.org';
            const newDm = '!created1:example.org';
            client.member(_loose, newcomer, displayName: 'Nora');
            final made = client.createGate = Completer<void>();
            final container = await start(tester);
            await tester.tap(field(_loose));
            await chord(tester, LogicalKeyboardKey.keyK, control: true);
            await tester.enterText(
              find.byKey(const Key('search_input')),
              'Nora',
            );
            await tester.pump(const Duration(milliseconds: 200));
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            // The chat that is being made has a spinner, which never settles.
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            await tester.pump(const Duration(milliseconds: 400));
            final early = find.byKey(const Key('starting_chat_field'));
            expect(
              tester.widget<TextField>(early).focusNode!.hasPrimaryFocus,
              isTrue,
            );
            await tester.enterText(early, 'Hey');
            if (elsewhere) {
              openRoomIn(container, _loose);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 400));
              await tester.enterText(field(_loose), 'half a sen');
            }
            made.complete();
            await tester.pumpAndSettle();
            expect(
              container.read(selectedRoomIdProvider),
              elsewhere ? _loose : newDm,
            );
            expect(caretIn(tester, elsewhere ? _loose : newDm), isTrue);
            expect(container.read(messageDraftsProvider)[newDm], 'Hey');
          },
        );
      }

      testWidgets('of a new direct chat open in the other pane', (
        tester,
      ) async {
        const newcomer = '@nora:example.org';
        client.member(_loose, newcomer, displayName: 'Nora');
        final made = client.createGate = Completer<void>();
        final container = await start(tester);
        Future<void> settle() async {
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 400));
          }
        }

        Future<void> pickNora() async {
          await chord(tester, LogicalKeyboardKey.keyK, control: true);
          await tester.enterText(find.byKey(const Key('search_input')), 'Nora');
          await settle();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await settle();
        }

        await pickNora();
        container.read(splitViewProvider.notifier).openBeside(_loose);
        await settle();
        await tester.tap(field(_loose));
        await settle();
        expect(caretIn(tester, _loose), isTrue);
        await pickNora();
        final early = tester.widget<TextField>(
          find.byKey(const Key('starting_chat_field')),
        );
        expect(early.focusNode!.hasPrimaryFocus, isTrue);
        made.complete();
        await tester.pumpAndSettle();
        expect(caretIn(tester, '!created1:example.org'), isTrue);
      });

      testWidgets('of a chat being made, picked by its room', (tester) async {
        const newcomer = '@nora:example.org';
        const early = '!early:example.org';
        client.member(_loose, newcomer, displayName: 'Nora');
        final made = client.createGate = Completer<void>();
        final container = await start(tester);
        Future<void> settle() async {
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 400));
          }
        }

        unawaited(
          container.read(startingChatsProvider.notifier).start(newcomer),
        );
        await settle();
        client.addRoom(early, creator: client.me).summary =
            RoomSummary.fromJson({'m.joined_member_count': 1});
        client.synced();
        await settle();
        expect(container.read(startingRoomsProvider), contains(early));
        await chord(tester, LogicalKeyboardKey.keyK, control: true);
        await tester.enterText(find.byKey(const Key('search_input')), 'empty');
        await settle();
        await tester.tap(find.byKey(const Key('search_result_room:$early')));
        await settle();
        final field = tester.widget<TextField>(
          find.byKey(const Key('starting_chat_field')),
        );
        expect(field.focusNode!.hasPrimaryFocus, isTrue);
        made.complete();
        await tester.pumpAndSettle();
      });

      testWidgets('but a room opened otherwise does not', (tester) async {
        final container = await start(tester);
        openRoomIn(container, _inSpace);
        await tester.pumpAndSettle();
        expect(caretIn(tester, _inSpace), isFalse);
      });

      group('and so does coming back to the window', () {
        void leave(WidgetTester tester) => tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);

        void comeBack(WidgetTester tester) => tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);

        Future<ProviderContainer> startAway(WidgetTester tester) async {
          final container = await start(tester);
          final sub = container.listen(windowReturnProvider, (_, _) {});
          addTearDown(sub.close);
          addTearDown(() => comeBack(tester));
          return container;
        }

        // The default in tests is a phone, whose keyboard would come up.
        final desktop = TargetPlatformVariant.desktop();

        testWidgets('with a chat open', (tester) async {
          await startAway(tester);
          expect(caretIn(tester, _loose), isFalse);
          leave(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
        }, variant: desktop);

        testWidgets('with a direct chat still being made', (tester) async {
          const newcomer = '@nora:example.org';
          client.member(_loose, newcomer, displayName: 'Nora');
          final made = client.createGate = Completer<void>();
          final container = await startAway(tester);
          Future<void> settle() async {
            for (var i = 0; i < 3; i++) {
              await tester.pump(const Duration(milliseconds: 400));
            }
          }

          unawaited(
            container.read(startingChatsProvider.notifier).start(newcomer),
          );
          openRoomIn(container, startingChatId(newcomer));
          await settle();
          FocusNode early() => tester
              .widget<TextField>(find.byKey(const Key('starting_chat_field')))
              .focusNode!;
          expect(early().hasPrimaryFocus, isFalse);
          leave(tester);
          comeBack(tester);
          await settle();
          expect(early().hasPrimaryFocus, isTrue);
          // An Enter still held makes no new lines, one pressed later does.
          await container
              .read(chatPrefsProvider.notifier)
              .update((p) => p.copyWith(ctrlEnterSends: true));
          bool handled(KeyEvent event) =>
              early().ancestors
                  .firstWhere((node) => node.onKeyEvent != null)
                  .onKeyEvent!(early(), event) ==
              KeyEventResult.handled;
          const down = KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.enter,
            logicalKey: LogicalKeyboardKey.enter,
            timeStamp: Duration.zero,
          );
          expect(handled(down), isTrue);
          expect(
            handled(
              const KeyRepeatEvent(
                physicalKey: PhysicalKeyboardKey.enter,
                logicalKey: LogicalKeyboardKey.enter,
                timeStamp: Duration.zero,
              ),
            ),
            isTrue,
          );
          handled(
            const KeyUpEvent(
              physicalKey: PhysicalKeyboardKey.enter,
              logicalKey: LogicalKeyboardKey.enter,
              timeStamp: Duration.zero,
            ),
          );
          expect(handled(down), isFalse);
          // Its room is there just as somebody comes back.
          early().unfocus();
          await settle();
          leave(tester);
          comeBack(tester);
          made.complete();
          await tester.pumpAndSettle();
          expect(caretIn(tester, '!created1:example.org'), isTrue);
        }, variant: desktop);

        testWidgets('not in an edit where such a chat ends up', (tester) async {
          const newcomer = '@nora:example.org';
          const newDm = '!created1:example.org';
          client.member(_loose, newcomer, displayName: 'Nora');
          final made = client.createGate = Completer<void>();
          final container = await startAway(tester);
          unawaited(
            container.read(startingChatsProvider.notifier).start(newcomer),
          );
          openRoomIn(container, startingChatId(newcomer));
          Future<void> settle() async {
            for (var i = 0; i < 3; i++) {
              await tester.pump(const Duration(milliseconds: 400));
            }
          }

          await settle();
          // Held down since before the field got the caret.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
          final early = tester
              .widget<TextField>(find.byKey(const Key('starting_chat_field')))
              .focusNode!;
          early.requestFocus();
          await settle();
          final keys = early.ancestors.firstWhere((n) => n.onKeyEvent != null);
          expect(
            keys.onKeyEvent!(
              early,
              const KeyRepeatEvent(
                physicalKey: PhysicalKeyboardKey.enter,
                logicalKey: LogicalKeyboardKey.enter,
                timeStamp: Duration.zero,
              ),
            ),
            KeyEventResult.handled,
          );
          await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
          early.unfocus();
          await settle();
          leave(tester);
          made.complete();
          await tester.pumpAndSettle();
          expect(container.read(selectedRoomIdProvider), newDm);
          final targets = container.read(composerTargetsProvider.notifier);
          targets.edit(
            Event(
              content: {'msgtype': MessageTypes.Text, 'body': 'old'},
              type: EventTypes.Message,
              eventId: r'$1',
              senderId: client.me,
              originServerTs: DateTime(2026),
              room: client.getRoomById(newDm)!,
            ),
            text: 'old',
          );
          await tester.pumpAndSettle();
          // Beginning the edit has asked for the focus, which the hand-over
          // of a chat being made does not.
          tester.widget<EditableText>(field(newDm)).focusNode.unfocus();
          await tester.pumpAndSettle();
          // Lost just before leaving, the window would get it back.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 350)),
          );
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, newDm), isFalse);
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, newDm), isFalse);
          // Without the edit it is a room like any other.
          targets.clear(newDm);
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, newDm), isTrue);
        }, variant: desktop);

        testWidgets('with a direct chat that failed', (tester) async {
          const newcomer = '@nora:example.org';
          client.member(_loose, newcomer, displayName: 'Nora');
          final made = client.createGate = Completer<void>();
          final container = await startAway(tester);
          unawaited(
            container.read(startingChatsProvider.notifier).start(newcomer),
          );
          openRoomIn(container, startingChatId(newcomer));
          await tester.pump();
          made.completeError(
            MatrixException.fromJson({'errcode': 'M_FORBIDDEN'}),
          );
          // No spinner any more that keeps drawing.
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<TextField>(find.byKey(const Key('starting_chat_field')))
                .focusNode!
                .hasPrimaryFocus,
            isTrue,
          );
        }, variant: desktop);

        testWidgets('with the room of one, there early', (tester) async {
          const newcomer = '@nora:example.org';
          const early = '!early:example.org';
          client.member(_loose, newcomer, displayName: 'Nora');
          final made = client.createGate = Completer<void>();
          final container = await startAway(tester);
          unawaited(
            container.read(startingChatsProvider.notifier).start(newcomer),
          );
          await tester.pump(const Duration(milliseconds: 400));
          client.addRoom(early, creator: client.me).summary =
              RoomSummary.fromJson({'m.joined_member_count': 1});
          client.synced();
          await tester.pump(const Duration(milliseconds: 400));
          expect(container.read(startingRoomsProvider), contains(early));
          container
              .read(selectedRoomIdsProvider.notifier)
              .select(spaceId: kOtherRoomsId, roomId: early);
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 400));
          }
          leave(tester);
          comeBack(tester);
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 400));
          }
          expect(caretIn(tester, early), isTrue);
          made.complete();
          await tester.pumpAndSettle();
        }, variant: desktop);

        testWidgets('with two, in the active one', (tester) async {
          final container = await startAway(tester);
          container.read(splitViewProvider.notifier).openBeside(_inSpace);
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _inSpace), isTrue);
          container.read(splitViewProvider.notifier).focus(second: false);
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
        }, variant: desktop);

        testWidgets('or a notification for the other one', (tester) async {
          final container = await startAway(tester);
          container.read(splitViewProvider.notifier).openBeside(_inSpace);
          await tester.pumpAndSettle();
          openRoomIn(container, _loose);
          container.read(windowReturnProvider).write(_loose);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
          openRoomIn(container, _inSpace);
          container.read(windowReturnProvider).write(_inSpace);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _inSpace), isTrue);
          expect(caretIn(tester, _loose), isFalse);
        }, variant: desktop);

        testWidgets('but the search keeps the keyboard', (tester) async {
          await startAway(tester);
          await chord(tester, LogicalKeyboardKey.keyK, control: true);
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
          final search = tester.widget<EditableText>(
            find.descendant(
              of: find.byKey(const Key('search_input')),
              matching: find.byType(EditableText),
            ),
          );
          expect(search.focusNode.hasPrimaryFocus, isTrue);
        }, variant: desktop);

        testWidgets('but the first-start tour keeps it', (tester) async {
          final container = await startAway(tester);
          container.read(tourProvider.notifier).start();
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
        }, variant: desktop);

        testWidgets('but a click decides itself', (tester) async {
          await startAway(tester);
          leave(tester);
          comeBack(tester);
          await tester.tapAt(const Offset(720, 400));
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
        }, variant: desktop);

        testWidgets('also one heard of before the window', (tester) async {
          await startAway(tester);
          leave(tester);
          await tester.tapAt(const Offset(720, 400));
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
          // The next return is without one.
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
        }, variant: desktop);

        testWidgets('but not while the window is behind again', (tester) async {
          final container = await startAway(tester);
          leave(tester);
          comeBack(tester);
          await tester.idle();
          leave(tester);
          container.read(windowReturnProvider).write(_loose);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
        }, variant: desktop);

        testWidgets('and a held Enter sends nothing', (tester) async {
          await startAway(tester);
          // Also with the caret there all along.
          await tester.enterText(field(_loose), 'half');
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
          final live = ProviderScope.containerOf(
            tester.element(find.byType(FloatingShell)),
          ).read(liveComposersProvider);
          final before = live.touches;
          // Told of on coming back, it is no key pressed since.
          await tester.sendKeyEvent(LogicalKeyboardKey.capsLock);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
          expect(live.touches, before);
          expect(
            tester.widget<EditableText>(field(_loose)).controller.text,
            'half',
          );
          // Nor one let go of at once, however late a busy app hears of it.
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          final node = FocusManager.instance.primaryFocus!.ancestors.firstWhere(
            (node) => node.onKeyEvent != null,
          );
          node.onKeyEvent!(
            node,
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.enter,
              logicalKey: LogicalKeyboardKey.enter,
              timeStamp: Duration(seconds: 5),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          node.onKeyEvent!(
            node,
            const KeyUpEvent(
              physicalKey: PhysicalKeyboardKey.enter,
              logicalKey: LogicalKeyboardKey.enter,
              timeStamp: Duration(seconds: 5, milliseconds: 10),
            ),
          );
          await tester.pumpAndSettle();
          expect(live.touches, before);
          // Let go like any other press right after coming back, it does.
          leave(tester);
          await tester.pumpAndSettle();
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(live.touches, greaterThan(before));
        }, variant: desktop);

        testWidgets('a field left by the browser gets it back', (tester) async {
          await startAway(tester);
          final focus = FocusNode();
          final overlay = OverlayEntry(
            builder: (_) => Material(child: TextField(focusNode: focus)),
          );
          addTearDown(focus.dispose);
          addTearDown(overlay.dispose);
          addTearDown(overlay.remove);
          tester
              .state<OverlayState>(find.byType(Overlay).first)
              .insert(overlay);
          await tester.pumpAndSettle();
          focus.requestFocus();
          await tester.pumpAndSettle();
          // The web engine closes the text input as the page loses the focus.
          focus.unfocus();
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(focus.hasPrimaryFocus, isTrue);
        }, variant: desktop);

        testWidgets('picking files too', (tester) async {
          const channel = MethodChannel('plugins.flutter.io/file_selector');
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(channel, (_) async => null);
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final container = await start(tester);
          await tester.enterText(field(_loose), 'see attachment');
          final live = container.read(liveComposersProvider);
          final before = live.touches;
          await tester.tap(find.byKey(const Key('composer_add')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('composer_add_media')));
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
          // The Enter that closed the dialog, still held.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
          expect(live.touches, before);
        }, variant: desktop);

        testWidgets('unless a notification opened the room', (tester) async {
          final container = await startAway(tester);
          final focus = FocusNode();
          final overlay = OverlayEntry(
            builder: (_) => Material(child: TextField(focusNode: focus)),
          );
          addTearDown(focus.dispose);
          addTearDown(overlay.dispose);
          addTearDown(overlay.remove);
          tester
              .state<OverlayState>(find.byType(Overlay).first)
              .insert(overlay);
          await tester.pumpAndSettle();
          focus.requestFocus();
          await tester.pumpAndSettle();
          // In front only for a moment, it is not forgotten.
          leave(tester);
          comeBack(tester);
          await tester.idle();
          leave(tester);
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(focus.hasPrimaryFocus, isTrue);
          leave(tester);
          container.read(windowReturnProvider).write(_loose);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
          // Or another room came up there meanwhile.
          focus.requestFocus();
          await tester.pumpAndSettle();
          leave(tester);
          openRoomIn(container, _inSpace);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _inSpace), isTrue);
          // With a field of its own to write in, such as a thread.
          leave(tester);
          openRoomIn(container, _loose);
          comeBack(tester);
          focus.requestFocus();
          await tester.pumpAndSettle();
          expect(focus.hasPrimaryFocus, isTrue);
        }, variant: desktop);

        testWidgets('not one in a side card out of sight', (tester) async {
          await startAway(tester);
          final prefs = ProviderScope.containerOf(
            tester.element(find.byType(FloatingShell)),
          ).read(shellPrefsProvider.notifier);
          Future<void> side(bool open) async {
            await prefs.update(
              (p) => p.copyWith(
                sideCardOpen: open,
                sideCardOpenWide: open,
                sideTab: SideTab.members,
              ),
            );
            await tester.pumpAndSettle();
          }

          await side(true);
          final search = find.descendant(
            of: find.byKey(const Key('side_members_search')),
            matching: find.byType(EditableText),
          );
          tester.widget<EditableText>(search).focusNode.requestFocus();
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
          await side(false);
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
        }, variant: desktop);

        testWidgets('one in a card over the room too', (tester) async {
          final container = await startAway(tester);
          final focus = FocusNode();
          addTearDown(focus.dispose);
          unawaited(
            showDialog<void>(
              context: tester.element(find.byType(FloatingShell)),
              builder: (_) => Material(child: TextField(focusNode: focus)),
            ),
          );
          await tester.pumpAndSettle();
          leave(tester);
          // As a thread does whose files arrived meanwhile.
          container.read(windowReturnProvider).returnTo(focus, null);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(focus.hasPrimaryFocus, isTrue);
          // Never written in before, it still shows its caret.
          expect(
            tester
                .widget<EditableText>(
                  find.byWidgetPredicate(
                    (w) => w is EditableText && w.focusNode == focus,
                  ),
                )
                .controller
                .selection
                .isValid,
            isTrue,
          );
        }, variant: desktop);

        testWidgets('and a caption waits for its files', (tester) async {
          const channel = MethodChannel('plugins.flutter.io/file_selector');
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(
            channel,
            (_) async => ['/nowhere/photo.png'],
          );
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final limit = Completer<int?>();
          await pump(tester, uploadLimit: limit.future);
          final container = ProviderScope.containerOf(
            tester.element(find.byType(FloatingShell)),
          );
          openRoomIn(container, _loose);
          await tester.pumpAndSettle();
          await tester.enterText(field(_loose), 'caption');
          await tester.pumpAndSettle();
          ComposerSendButton button() =>
              tester.widget(find.byType(ComposerSendButton).first);
          expect(button().onPressed, isNotNull);
          await tester.tap(find.byKey(const Key('composer_add')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('composer_add_media')));
          for (var i = 0; i < 5; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(button().onPressed, isNull);
          expect(button().sending, isTrue);
          await tester.runAsync(() async {
            limit.complete(null);
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });
          await tester.pumpAndSettle();
          expect(button().sending, isFalse);
          expect(caretIn(tester, _loose), isTrue);
          // Not from behind, but on the way back.
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          final dialog = Completer<Object?>();
          messenger.setMockMethodCallHandler(channel, (_) => dialog.future);
          await tester.tap(find.byKey(const Key('composer_add')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('composer_add_media')));
          await tester.pumpAndSettle();
          leave(tester);
          dialog.complete(null);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
        }, variant: desktop);

        testWidgets('but not while files are on their way', (tester) async {
          final container = await startAway(tester);
          // Another composer of the window, such as a thread, will take it.
          final live = container.read(liveComposersProvider);
          final other = live.all.first;
          live.picking.add(other);
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isFalse);
          live.picking.remove(other);
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
        }, variant: desktop);

        testWidgets('and a held Escape gives up no reply', (tester) async {
          final container = await startAway(tester);
          final room = container.read(clientProvider).getRoomById(_loose)!;
          container
              .read(composerTargetsProvider.notifier)
              .replyTo(
                Event(
                  content: {'msgtype': MessageTypes.Text, 'body': 'hi'},
                  type: EventTypes.Message,
                  eventId: '\$1',
                  senderId: '@ada:example.org',
                  originServerTs: DateTime(2026),
                  room: room,
                ),
              );
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          Object? target() => container.read(composerTargetProvider(_loose));
          await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
          expect(target(), isNotNull);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          expect(target(), isNull);
          await tester.pumpAndSettle();
        }, variant: desktop);

        testWidgets('but selected text stays selected', (tester) async {
          await startAway(tester);
          final focus = FocusNode();
          final text = TextEditingController(text: 'some message');
          addTearDown(focus.dispose);
          addTearDown(text.dispose);
          final overlay = OverlayEntry(
            builder: (_) => Material(
              child: TextField(
                controller: text,
                focusNode: focus,
                readOnly: true,
              ),
            ),
          );
          addTearDown(overlay.dispose);
          addTearDown(overlay.remove);
          tester
              .state<OverlayState>(find.byType(Overlay).first)
              .insert(overlay);
          await tester.pumpAndSettle();
          focus.requestFocus();
          text.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
          await tester.pumpAndSettle();
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(focus.hasPrimaryFocus, isTrue);
          // Only clicked, it does not need the keyboard.
          text.selection = const TextSelection.collapsed(offset: 4);
          leave(tester);
          comeBack(tester);
          await tester.pumpAndSettle();
          expect(caretIn(tester, _loose), isTrue);
        }, variant: desktop);
      });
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

    testWidgets('with no room open the background shows through the column', (
      tester,
    ) async {
      await pump(tester, size: const Size(2512, 1351));
      final empty = find.byType(EmptyChatView);
      // Narrower than the space between the cards: a surface of its own would
      // stand in the background with hard edges.
      expect(tester.getSize(empty).width, lessThan(1400));
      expect(empty, isNot(paints..rect()));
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

    group('unread on pinned chats', () {
      Finder within(String key, Finder matching) =>
          find.descendant(of: find.byKey(Key(key)), matching: matching);
      const pinned = ['top_dm_$_dm', 'dock_dm_$_dm'];
      final dot = find.byKey(const Key('avatar_marked_unread_$_dm'));

      Future<void> pumpPinned(WidgetTester tester) async {
        await pump(
          tester,
          values: {
            'pinned_dms_top_v1:@me:example.org': [_dm],
            'pinned_dms_v1:@me:example.org': [_dm],
          },
        );
        await showHome(tester);
      }

      FontWeight? nameWeight(WidgetTester tester) => tester
          .widget<Text>(within(pinned.first, find.byType(Text)).last)
          .style
          ?.fontWeight;

      void mark({required bool unread}) =>
          client.getRoomById(_dm)!.roomAccountData['m.marked_unread'] =
              BasicEvent(type: 'm.marked_unread', content: {'unread': unread});

      testWidgets('marked by hand: a dot, gone once it is read', (
        tester,
      ) async {
        mark(unread: true);
        await pumpPinned(tester);
        for (final key in pinned) {
          expect(within(key, dot), findsOneWidget);
          expect(within(key, find.byType(UnreadBadge)), findsNothing);
        }
        expect(nameWeight(tester), FontWeight.w700);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(within(pinned.first, dot)));
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('Marked as unread'), findsOneWidget);
        await mouse.removePointer();
        await tester.pumpAndSettle();

        mark(unread: false);
        client.synced();
        await tester.pumpAndSettle();
        expect(dot, findsNothing);
        expect(nameWeight(tester), FontWeight.w500);
      });

      testWidgets('new messages: the number, marked or not', (tester) async {
        mark(unread: true);
        client.getRoomById(_dm)!.notificationCount = 2;
        await pumpPinned(tester);
        for (final key in pinned) {
          expect(within(key, find.text('2')), findsOneWidget);
        }
        expect(dot, findsNothing);
      });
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

    testWidgets('dragging a chat out of a zone unpins it and says so', (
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

      expect(find.textContaining('Unpinned '), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.textContaining('Unpinned '), findsNothing);
    });

    group('chats among the spaces of the dock', () {
      const pinsKey = 'pinned_dms_v1:@me:example.org';
      const orderKey = 'space_order_v1:@me:example.org';
      const chatsKey = 'dock_chats_v1:@me:example.org';
      const open = {'shell_prefs_v1': '{"dockAutoHide":false}'};

      ProviderContainer read(WidgetTester tester) =>
          ProviderScope.containerOf(tester.element(find.byType(FloatingShell)));
      Finder space(String id) => find.byKey(Key('dock_$id'));
      Finder chat(String id) => find.byKey(Key('dock_dm_$id'));
      bool lit(WidgetTester tester, String id) =>
          tester.widget<DockButton>(space(id)).selected;

      Future<TestGesture> lift(WidgetTester tester, Finder from) async {
        final gesture = await tester.startGesture(
          tester.getCenter(from),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(0, 20));
        await tester.pumpAndSettle();
        return gesture;
      }

      testWidgets('a room is dragged there from its list', (tester) async {
        await pump(tester, values: open);
        final gesture = await lift(
          tester,
          find.byKey(const Key('room_tile_$_loose')),
        );
        expect(find.text('Drop in the dock'), findsOneWidget);
        await gesture.moveTo(
          tester.getCenter(space(_space)) + const Offset(0, 60),
        );
        await tester.pumpAndSettle();
        expect(find.text('Add to the dock'), findsOneWidget);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(read(tester).read(spaceOrderProvider), [
          kOtherRoomsId,
          _space,
          _loose,
        ]);
        expect(read(tester).read(pinnedDmsProvider), isEmpty);
        expect(chat(_loose), findsOneWidget);
        // Still listed.
        expect(
          find.byKey(const Key('room_pinned_dock_$_loose')),
          findsOneWidget,
        );

        // Dragged from the list again, it is moved rather than doubled.
        final again = await lift(
          tester,
          find.byKey(const Key('room_tile_$_loose')),
        );
        await again.moveTo(
          tester.getCenter(space(_space)) - const Offset(0, 15),
        );
        await tester.pumpAndSettle();
        expect(find.text('Move here'), findsOneWidget);
        await again.up();
        await tester.pumpAndSettle();
        expect(read(tester).read(spaceOrderProvider), [
          kOtherRoomsId,
          _loose,
          _space,
        ]);
        expect(chat(_loose), findsOneWidget);
      });

      testWidgets('a shaky click still opens it', (tester) async {
        await pump(
          tester,
          values: {
            ...open,
            chatsKey: [_inSpace],
          },
        );
        final c = read(tester);
        for (final (id, target) in [
          (_loose, find.byKey(const Key('room_tile_$_loose'))),
          (_inSpace, chat(_inSpace)),
        ]) {
          final gesture = await tester.startGesture(
            tester.getCenter(target),
            kind: PointerDeviceKind.mouse,
          );
          await gesture.moveBy(const Offset(0, 10));
          await gesture.up();
          await tester.pumpAndSettle();
          expect(c.read(selectedRoomIdProvider), id);
        }
      });

      testWidgets('a room is dragged into the pin zone', (tester) async {
        await pump(tester, values: open);
        final gesture = await lift(
          tester,
          find.byKey(const Key('room_tile_$_loose')),
        );
        await gesture.moveTo(
          tester.getCenter(find.byKey(const Key('dock_pin_zone'))),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pin to the dock'), findsOneWidget);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(read(tester).read(pinnedDmsProvider), [_loose]);
      });

      testWidgets('let go outside, a chat leaves the dock', (tester) async {
        await pump(
          tester,
          values: {
            ...open,
            orderKey: [kOtherRoomsId, _dm, _space],
            chatsKey: [_dm],
          },
        );
        final gesture = await lift(tester, chat(_dm));
        await gesture.moveTo(const Offset(900, 500));
        await tester.pumpAndSettle();
        expect(find.text('Release to remove'), findsOneWidget);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(read(tester).read(spaceOrderProvider), [kOtherRoomsId, _space]);
        expect(read(tester).read(dockedChatsProvider), isEmpty);
        expect(chat(_dm), findsNothing);
        expect(find.textContaining('Removed '), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      });

      testWidgets('a slip of the mouse neither removes nor pins it', (
        tester,
      ) async {
        await pump(
          tester,
          values: {
            ...open,
            orderKey: [_dm, kOtherRoomsId, _space],
            chatsKey: [_dm],
          },
        );
        for (final by in const [Offset(20, 0), Offset(0, -20), Offset(0, 20)]) {
          final gesture = await tester.startGesture(
            tester.getCenter(chat(_dm)),
            kind: PointerDeviceKind.mouse,
          );
          await gesture.moveBy(by);
          await tester.pumpAndSettle();
          await gesture.up();
          await tester.pumpAndSettle();
        }
        expect(read(tester).read(pinnedDmsProvider), isEmpty);
        expect(read(tester).read(spaceOrderProvider), [
          _dm,
          kOtherRoomsId,
          _space,
        ]);
      });

      testWidgets('dragged from the zone to a place among them', (
        tester,
      ) async {
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_loose],
          },
        );
        final below = tester.getCenter(space(_space)) + const Offset(0, 60);
        final gesture = await lift(tester, chat(_loose));
        await gesture.moveTo(below);
        await tester.pumpAndSettle();
        expect(find.text('Unpin and move here'), findsOneWidget);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(read(tester).read(pinnedDmsProvider), isEmpty);
        expect(read(tester).read(spaceOrderProvider), [
          kOtherRoomsId,
          _space,
          _loose,
        ]);
      });

      testWidgets('a click opens it where it is filed, and lights it', (
        tester,
      ) async {
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_inSpace],
          },
        );
        await tester.tap(chat(_inSpace));
        await tester.pumpAndSettle();
        final c = read(tester);
        expect(c.read(selectedSpaceIdProvider), _space);
        expect(c.read(selectedRoomIdProvider), _inSpace);
        expect(tester.widget<DockChatButton>(chat(_inSpace)).selected, isTrue);
        expect(lit(tester, _space), isFalse);

        // Its space goes to the overview, as nothing else would change.
        await tester.tap(space(_space));
        await tester.pumpAndSettle();
        expect(c.read(selectedRoomIdProvider), isNull);
        expect(lit(tester, _space), isTrue);
      });

      testWidgets('a slip on a row the hidden dock slides over adds nothing', (
        tester,
      ) async {
        await pump(tester);
        final row = find.byKey(const Key('room_tile_$_loose'));
        // Where the dock comes in.
        final gesture = await tester.startGesture(
          Offset(tester.getRect(row).left + 6, tester.getCenter(row).dy),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(0, 20));
        await tester.pumpAndSettle();
        expect(dockOpacity(tester), 1);
        await gesture.moveBy(const Offset(0, 2));
        await tester.pumpAndSettle();
        expect(find.text('Add to the dock'), findsNothing);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(read(tester).read(dockChatsProvider).items, isEmpty);
      });

      testWidgets('a click stays in the selected space when that lists it', (
        tester,
      ) async {
        const other = '!another:example.org';
        client.addRoom(other, name: 'Another', space: true);
        client.child(other, _inSpace);
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_inSpace],
          },
        );
        final c = read(tester);
        for (final id in [_space, other]) {
          c.read(selectedSpaceIdProvider.notifier).select(id);
          await tester.pumpAndSettle();
          await tester.tap(chat(_inSpace));
          await tester.pumpAndSettle();
          expect(c.read(selectedSpaceIdProvider), id);
          expect(c.read(selectedRoomIdProvider), _inSpace);
        }
      });

      testWidgets('the room menu pins it and takes it out', (tester) async {
        await pump(
          tester,
          values: {
            ...open,
            orderKey: [kOtherRoomsId, _space, _loose],
            chatsKey: [_loose],
          },
        );
        await tester.tap(chat(_loose), buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        expect(find.text('Pin to the top'), findsNothing);
        expect(find.text('Pin to the dock'), findsOneWidget);
        await tester.tap(find.text('Remove from the dock'));
        await tester.pumpAndSettle();
        expect(chat(_loose), findsNothing);

        await tester.tap(
          find.byKey(const Key('room_tile_$_loose')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Remove from the dock'), findsNothing);
        await tester.tap(find.text('Pin to the dock'));
        await tester.pumpAndSettle();
        expect(read(tester).read(pinnedDmsProvider), [_loose]);
      });
    });

    group('spaces in the dock', () {
      const second = '!second:example.org';
      const sub = '!sub:example.org';
      const pinsKey = 'pinned_dms_v1:@me:example.org';
      const orderKey = 'space_order_v1:@me:example.org';
      const open = {'shell_prefs_v1': '{"dockAutoHide":false}'};

      setUp(() => client.addRoom(second, name: 'Uni', space: true));

      ProviderContainer read(WidgetTester tester) =>
          ProviderScope.containerOf(tester.element(find.byType(FloatingShell)));
      List<String> drawn(WidgetTester tester) => [
        for (final entry in read(tester).read(dockEntriesProvider).items)
          entry.id,
      ];
      Finder tile(String id) => find.byKey(Key('dock_$id'));

      Future<TestGesture> lift(WidgetTester tester, String id) async {
        final gesture = await tester.startGesture(
          tester.getCenter(tile(id)),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(20, 0));
        await tester.pumpAndSettle();
        return gesture;
      }

      Future<void> drop(WidgetTester tester, TestGesture gesture) async {
        await gesture.up();
        await tester.pumpAndSettle();
        expect(read(tester).read(dmDragProvider), isNull);
      }

      testWidgets('Other rooms is dragged like any space', (tester) async {
        await pump(tester, values: open);
        expect(drawn(tester), [kHomeSpaceId, kOtherRoomsId, _space, second]);
        final gesture = await lift(tester, kOtherRoomsId);
        await gesture.moveTo(
          tester.getCenter(tile(second)) + const Offset(0, 40),
        );
        await tester.pumpAndSettle();
        expect(find.text('Move here'), findsOneWidget);
        expect(find.byKey(const Key('dock_space_slot')), findsOneWidget);
        await drop(tester, gesture);

        expect(drawn(tester), [kHomeSpaceId, _space, second, kOtherRoomsId]);
        expect(read(tester).read(prefsProvider).getStringList(orderKey), [
          _space,
          second,
          kOtherRoomsId,
        ]);
        expect(
          tester.getTopLeft(tile(kOtherRoomsId)).dy,
          greaterThan(tester.getTopLeft(tile(second)).dy),
        );
      });

      testWidgets('a space let go outside goes back to its place', (
        tester,
      ) async {
        await pump(tester, values: open);
        final gesture = await lift(tester, second);
        await gesture.moveTo(const Offset(900, 500));
        await tester.pumpAndSettle();
        expect(find.text('Drop in the dock'), findsOneWidget);
        await drop(tester, gesture);
        expect(drawn(tester), [kHomeSpaceId, kOtherRoomsId, _space, second]);
        expect(read(tester).read(prefsProvider).containsKey(orderKey), isFalse);
      });

      testWidgets('pinned between people, and not listed twice', (
        tester,
      ) async {
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_dm],
          },
        );
        final gesture = await lift(tester, second);
        expect(find.byKey(const Key('top_pin_zone')), findsNothing);
        await gesture.moveTo(
          tester.getCenter(find.byKey(const Key('dock_dm_$_dm'))) -
              const Offset(0, 15),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pin to the dock'), findsOneWidget);
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), [second, _dm]);
        expect(tile(second), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('dock_pin_zone')),
            matching: tile(second),
          ),
          findsOneWidget,
        );
        expect(drawn(tester), [kHomeSpaceId, second, kOtherRoomsId, _space]);
      });

      testWidgets('dragged out of the zone it is where it was', (tester) async {
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_space],
            orderKey: [second, _space, kOtherRoomsId],
          },
        );
        expect(drawn(tester), [kHomeSpaceId, _space, second, kOtherRoomsId]);
        final gesture = await lift(tester, _space);
        await gesture.moveTo(const Offset(900, 500));
        await tester.pumpAndSettle();
        expect(find.text('Release to unpin'), findsOneWidget);
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), isEmpty);
        expect(drawn(tester), [kHomeSpaceId, second, _space, kOtherRoomsId]);
      });

      testWidgets('dragged from the zone to a place in the list', (
        tester,
      ) async {
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_space],
          },
        );
        final below = tester.getCenter(tile(second)) + const Offset(0, 60);
        final gesture = await lift(tester, _space);
        await gesture.moveTo(below);
        await tester.pumpAndSettle();
        expect(find.text('Unpin and move here'), findsOneWidget);
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), isEmpty);
        expect(drawn(tester), [kHomeSpaceId, kOtherRoomsId, second, _space]);
      });

      testWidgets('a slip of the mouse on the first space does not pin it', (
        tester,
      ) async {
        await pump(tester, values: open);
        final gesture = await lift(tester, kOtherRoomsId);
        expect(find.byKey(const Key('dock_pin_zone')), findsOneWidget);
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), isEmpty);

        // Nor does it move one further down.
        await drop(tester, await lift(tester, second));
        expect(drawn(tester), [kHomeSpaceId, kOtherRoomsId, _space, second]);
      });

      testWidgets('subspaces go with their space, pinned or not', (
        tester,
      ) async {
        client.addRoom(sub, name: 'Below', space: true);
        client.child(_space, sub);
        await pump(tester, values: open);
        read(tester).read(selectedSpaceIdProvider.notifier).select(_space);
        await tester.pumpAndSettle();
        expect(drawn(tester), [
          kHomeSpaceId,
          kOtherRoomsId,
          _space,
          sub,
          second,
        ]);
        expect(find.byKey(const Key('dock_space_drag_$sub')), findsNothing);

        final gesture = await lift(tester, _space);
        expect(tile(sub), findsNothing);
        await gesture.moveTo(
          tester.getCenter(find.byKey(const Key('dock_pin_zone'))),
        );
        await tester.pumpAndSettle();
        await drop(tester, gesture);
        expect(drawn(tester), [
          kHomeSpaceId,
          _space,
          sub,
          kOtherRoomsId,
          second,
        ]);
        expect(
          find.descendant(
            of: find.byKey(const Key('dock_pin_zone')),
            matching: tile(sub),
          ),
          findsOneWidget,
        );
      });

      testWidgets('a space joined after the first drag goes last', (
        tester,
      ) async {
        await pump(
          tester,
          values: {
            ...open,
            orderKey: [_space, kOtherRoomsId],
          },
        );
        expect(drawn(tester), [kHomeSpaceId, _space, kOtherRoomsId, second]);
      });

      testWidgets('the right-click menu pins Other rooms and unpins it', (
        tester,
      ) async {
        await pump(tester, values: open);
        await tester.tap(tile(kOtherRoomsId), buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pin to the dock'));
        await tester.pumpAndSettle();
        expect(read(tester).read(pinnedDmsProvider), [kOtherRoomsId]);

        await tester.tap(tile(kOtherRoomsId), buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Unpin from the dock'));
        await tester.pumpAndSettle();
        expect(read(tester).read(pinnedDmsProvider), isEmpty);
      });

      testWidgets('a drag at the end of a long dock scrolls it', (
        tester,
      ) async {
        for (var i = 0; i < 25; i++) {
          client.addRoom('!s$i:example.org', name: 'Space $i', space: true);
        }
        await pump(tester, values: open);
        final dock = tester.getRect(find.byType(SpaceDock));
        final gesture = await lift(tester, kOtherRoomsId);
        final edge = tester
            .getRect(
              find.descendant(
                of: find.byType(SpaceDock),
                matching: find.byType(CustomScrollView),
              ),
            )
            .bottom;
        await gesture.moveTo(Offset(dock.center.dx, edge - 4));
        for (var i = 0; i < 200; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await drop(tester, gesture);
        expect(drawn(tester).last, kOtherRoomsId);
      });

      testWidgets('a flick in a single move counts', (tester) async {
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_space],
          },
        );
        Future<void> flick(String id, Offset to) async {
          final gesture = await tester.startGesture(
            tester.getCenter(tile(id)),
            kind: PointerDeviceKind.mouse,
          );
          await gesture.moveTo(to);
          await drop(tester, gesture);
        }

        await flick(
          kOtherRoomsId,
          tester.getCenter(tile(second)) + const Offset(0, 40),
        );
        expect(drawn(tester), [kHomeSpaceId, _space, second, kOtherRoomsId]);
        await flick(_space, const Offset(900, 500));
        expect(read(tester).read(pinnedDmsProvider), isEmpty);
      });

      testWidgets(
        'a flick of a space with subspaces lands where it was let go',
        (tester) async {
          for (var i = 0; i < 4; i++) {
            client.addRoom('!in$i:example.org', name: 'In $i', space: true);
            client.child(second, '!in$i:example.org');
          }
          client.addRoom('!b:example.org', name: 'B', space: true);
          client.addRoom('!c:example.org', name: 'C', space: true);
          for (final pinned in [false, true]) {
            await pump(
              tester,
              values: {
                ...open,
                if (pinned)
                  pinsKey: [second, '!b:example.org', '!c:example.org'],
              },
            );
            read(tester).read(selectedSpaceIdProvider.notifier).select(second);
            await tester.pumpAndSettle();
            final gesture = await tester.startGesture(
              tester.getCenter(tile(second)),
              kind: PointerDeviceKind.mouse,
            );
            await gesture.moveTo(
              tester.getCenter(tile('!b:example.org')) + const Offset(0, 10),
            );
            await drop(tester, gesture);
            final order = drawn(tester);
            expect(
              order.indexOf(second),
              order.indexOf('!b:example.org') + 1,
              reason: 'pinned: $pinned',
            );
            await tester.pumpWidget(const SizedBox());
          }
        },
      );

      testWidgets('the wheel brings a space to the pin zone', (tester) async {
        for (var i = 0; i < 30; i++) {
          client.addRoom('!s$i:example.org', name: 'Space $i', space: true);
        }
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_space, second],
          },
        );
        final list = find.descendant(
          of: find.byType(SpaceDock),
          matching: find.byType(Scrollable),
        );
        tester.state<ScrollableState>(list.first).position.jumpTo(500);
        await tester.pumpAndSettle();
        final at = tester.getRect(list.first).topCenter + const Offset(0, 130);
        final gesture = await tester.startGesture(
          at,
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(20, 0));
        await tester.pumpAndSettle();
        await tester.sendEventToBinding(
          PointerScrollEvent(position: at, scrollDelta: const Offset(0, -900)),
        );
        await tester.pumpAndSettle();
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), hasLength(3));
      });

      testWidgets('a space moved only sideways stays', (tester) async {
        await pump(tester, values: open);
        // The pin zone opens and pushes the dock down under the pointer.
        final gesture = await lift(tester, second);
        await gesture.moveBy(const Offset(8, 0));
        await tester.pumpAndSettle();
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), isEmpty);
        expect(read(tester).read(spaceOrderProvider), isEmpty);
      });

      testWidgets('the first space can go in the slot that opens for it', (
        tester,
      ) async {
        await pump(tester, values: open);
        var gesture = await lift(tester, kOtherRoomsId);
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), isEmpty);

        gesture = await lift(tester, kOtherRoomsId);
        await gesture.moveBy(const Offset(300, 0));
        await gesture.moveTo(
          tester.getCenter(find.byKey(const Key('dock_pin_slot'))),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pin to the dock'), findsOneWidget);
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), [kOtherRoomsId]);
      });

      testWidgets('a finger holds a space to drag it', (tester) async {
        await pump(tester, values: open);
        final finger = await tester.startGesture(
          tester.getCenter(tile(kOtherRoomsId)),
        );
        await tester.pump(const Duration(seconds: 1));
        await finger.moveTo(
          tester.getCenter(tile(second)) + const Offset(0, 40),
        );
        await tester.pumpAndSettle();
        await drop(tester, finger);
        expect(drawn(tester), [kHomeSpaceId, _space, second, kOtherRoomsId]);
      });

      testWidgets('a click that slips still opens a space', (tester) async {
        await pump(tester, values: open);
        final gesture = await tester.startGesture(
          tester.getCenter(tile(second)),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(10, 0));
        await drop(tester, gesture);
        expect(read(tester).read(selectedSpaceIdProvider), second);
      });

      testWidgets('picking up a space at the edge does not scroll', (
        tester,
      ) async {
        for (var i = 0; i < 25; i++) {
          client.addRoom('!s$i:example.org', name: 'Space $i', space: true);
        }
        await pump(tester, values: open);
        final list = find.descendant(
          of: find.byType(SpaceDock),
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(list.first).position;
        final gesture = await tester.startGesture(
          tester.getRect(list.first).bottomCenter - const Offset(0, 12),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(20, 0));
        await gesture.moveBy(const Offset(8, 2));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(read(tester).read(dmDragProvider), isNotNull);
        expect(position.pixels, 0);
        await drop(tester, gesture);
        expect(read(tester).read(spaceOrderProvider), isEmpty);
      });

      testWidgets('a space let go right after the wheel stays', (tester) async {
        for (var i = 0; i < 30; i++) {
          client.addRoom('!s$i:example.org', name: 'Space $i', space: true);
        }
        await pump(tester, values: open);
        final gesture = await lift(tester, '!s3:example.org');
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(tile('!s4:example.org')),
            scrollDelta: const Offset(0, 100),
          ),
        );
        await drop(tester, gesture);
        expect(read(tester).read(spaceOrderProvider), isEmpty);
      });

      testWidgets('the wheel moves the gap as well', (tester) async {
        for (var i = 0; i < 30; i++) {
          client.addRoom('!s$i:example.org', name: 'Space $i', space: true);
        }
        await pump(tester, values: open);
        final gesture = await lift(tester, kOtherRoomsId);
        final at = tester.getCenter(tile('!s3:example.org'));
        await gesture.moveTo(at);
        await tester.pumpAndSettle();
        await tester.sendEventToBinding(
          PointerScrollEvent(position: at, scrollDelta: const Offset(0, 500)),
        );
        await tester.pumpAndSettle();
        final slot = tester.getCenter(find.byKey(const Key('dock_space_slot')));
        expect((slot.dy - at.dy).abs(), lessThan(60));
        await drop(tester, gesture);
        expect(drawn(tester).indexOf(kOtherRoomsId), greaterThan(10));
      });

      testWidgets('a long pin zone keeps up while it scrolls', (tester) async {
        final ids = [for (var i = 0; i < 25; i++) '!s$i:example.org'];
        for (final id in ids) {
          client.addRoom(id, name: id, space: true);
        }
        await pump(tester, values: {...open, pinsKey: ids});
        final list = find.descendant(
          of: find.byType(SpaceDock),
          matching: find.byType(CustomScrollView),
        );
        final gesture = await lift(tester, ids[0]);
        final at = tester.getRect(list).bottomCenter - const Offset(0, 4);
        await gesture.moveTo(at);
        // Not all the way: it is still the pin zone under the pointer.
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final slot = tester.getRect(find.byKey(const Key('dock_pin_slot')));
        expect((slot.center.dy - at.dy).abs(), lessThan(60));
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider).first, ids[1]);
      });

      testWidgets('a space put back in its place changes nothing', (
        tester,
      ) async {
        await pump(
          tester,
          values: {
            ...open,
            pinsKey: [_space],
          },
        );
        final from = tester.getCenter(tile(kOtherRoomsId));
        final gesture = await lift(tester, kOtherRoomsId);
        await gesture.moveTo(from + const Offset(0, 40));
        await tester.pumpAndSettle();
        await gesture.moveTo(from);
        await tester.pumpAndSettle();
        await drop(tester, gesture);
        expect(read(tester).read(spaceOrderProvider), isEmpty);
      });

      testWidgets('a slip on a pinned space with subspaces leaves it', (
        tester,
      ) async {
        final ids = [for (var i = 0; i < 12; i++) '!s$i:example.org'];
        for (final id in ids) {
          client.addRoom(id, name: id, space: true);
        }
        for (var i = 0; i < 6; i++) {
          client.addRoom('!in$i:example.org', name: 'In $i', space: true);
          client.child(ids.last, '!in$i:example.org');
        }
        await pump(tester, values: {...open, pinsKey: ids});
        read(tester).read(selectedSpaceIdProvider.notifier).select(ids.last);
        await tester.pumpAndSettle();
        final list = find.descendant(
          of: find.byType(SpaceDock),
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(list.first).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        final gesture = await lift(tester, ids.last);
        await gesture.moveBy(const Offset(2, 0));
        await tester.pumpAndSettle();
        await drop(tester, gesture);
        expect(read(tester).read(pinnedDmsProvider), ids);
      });

      testWidgets('Other rooms stays first until it is moved', (tester) async {
        await pump(tester, values: open);
        await read(tester)
            .read(spaceOrderProvider.notifier)
            .placeBefore(second, _space, shown: [_space, second]);
        await tester.pumpAndSettle();
        expect(drawn(tester), [kHomeSpaceId, kOtherRoomsId, second, _space]);
      });

      testWidgets(
        'a pinned space over the top zone of Home is let go outside',
        (tester) async {
          await pump(
            tester,
            values: {
              ...open,
              pinsKey: [second],
              'pinned_dms_top_v1:@me:example.org': [_dm],
            },
          );
          await showHome(tester);
          final gesture = await lift(tester, second);
          await gesture.moveTo(
            tester.getCenter(find.byKey(const Key('top_dm_$_dm'))),
          );
          await tester.pumpAndSettle();
          expect(find.text('Release to unpin'), findsOneWidget);
          await drop(tester, gesture);
          expect(read(tester).read(pinnedDmsProvider), isEmpty);
        },
      );
    });

    testWidgets('a slip on the first chat of Home does not pin it', (
      tester,
    ) async {
      await pump(tester);
      await showHome(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('room_tile_$_dm'))),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(20, 0));
      await tester.pumpAndSettle();
      // Something changes in the dock meanwhile.
      await ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      ).read(pinnedDmsProvider.notifier).toggle(_space);
      await tester.pumpAndSettle();
      await gesture.up();
      await tester.pumpAndSettle();
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      expect(c.read(pinnedTopDmsProvider), isEmpty);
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

    group('joining a call from the lists and the header', () {
      void startCall(String roomId) => client.state(
        roomId,
        kCallMemberEventType,
        {
          'application': 'm.call',
          'call_id': '',
          'scope': 'm.room',
          'device_id': 'PHONE',
          'created_ts': DateTime.now().millisecondsSinceEpoch,
          'expires': const Duration(hours: 4).inMilliseconds,
        },
        stateKey: '_${_friend}_PHONE',
        sender: _friend,
      );

      // A bare pump: the ring around somebody in a call never settles.
      Future<ProviderContainer> open(
        WidgetTester tester,
        String spaceId, {
        bool enabled = true,
        Map<String, Object> values = const {},
      }) async {
        for (final id in [_loose, _dm]) {
          client.state(id, EventTypes.RoomPowerLevels, {
            'events': {kCallMemberEventType: 0},
          });
        }
        await pump(tester, values: values);
        final c = ProviderScope.containerOf(
          tester.element(find.byType(FloatingShell)),
        );
        await c.read(voicePrefsProvider.notifier).setDoubleClickToJoin(enabled);
        c.read(selectedSpaceIdProvider.notifier).select(spaceId);
        await tester.pumpAndSettle();
        return c;
      }

      Future<void> click(WidgetTester tester, Finder target) async {
        await tester.tap(target, kind: PointerDeviceKind.mouse);
        await tester.pump();
      }

      List<String> joined(ProviderContainer c) =>
          (c.read(callControllerProvider) as _JoinLog).joined;

      final looseRow = find.byKey(const Key('room_tile_$_loose'));

      testWidgets('an unhurried one joins, and the first click opens the '
          'room at once', (tester) async {
        startCall(_loose);
        final c = await open(tester, kOtherRoomsId);
        await click(tester, looseRow);
        expect(c.read(selectedRoomIdProvider), _loose);
        expect(joined(c), isEmpty);
        await tester.pump(const Duration(milliseconds: 400));
        await click(tester, looseRow);
        expect(joined(c), [_loose]);
        // A third click starts over rather than joining again.
        await click(tester, looseRow);
        expect(joined(c), [_loose]);
        await tester.pump(kDoubleClickWindow);
      });

      testWidgets('two separate clicks do not join', (tester) async {
        startCall(_loose);
        final c = await open(tester, kOtherRoomsId);
        await click(tester, looseRow);
        await tester.pump(const Duration(milliseconds: 600));
        await click(tester, looseRow);
        expect(joined(c), isEmpty);
        await tester.pump(kDoubleClickWindow);
      });

      testWidgets('nothing joins while the setting is off', (tester) async {
        startCall(_loose);
        final c = await open(tester, kOtherRoomsId, enabled: false);
        await click(tester, looseRow);
        await click(tester, looseRow);
        expect(joined(c), isEmpty);
      });

      testWidgets('no call starts where none is running', (tester) async {
        final c = await open(tester, kOtherRoomsId);
        await click(tester, looseRow);
        await click(tester, looseRow);
        expect(joined(c), isEmpty);
      });

      testWidgets('works on a chat pinned to the top', (tester) async {
        startCall(_dm);
        final c = await open(
          tester,
          kHomeSpaceId,
          values: {
            'pinned_dms_top_v1:@me:example.org': [_dm],
          },
        );
        final tile = find.byKey(const Key('top_dm_$_dm'));
        await click(tester, tile);
        await tester.pump(const Duration(milliseconds: 100));
        await click(tester, tile);
        expect(joined(c), [_dm]);
      });

      group('a person is called from their chat', () {
        const pinnedTop = {
          'pinned_dms_top_v1:@me:example.org': [_dm],
        };
        final header = find.byKey(const Key('chat_header_call'));
        final onFace = find.byKey(const Key('avatar_call_$_dm'));
        final inRow = find.descendant(
          of: find.byKey(const Key('room_tile_$_dm')),
          matching: find.byIcon(Icons.call),
        );

        Future<void> show(
          WidgetTester tester,
          ProviderContainer c,
          String spaceId,
          String roomId,
        ) async {
          c
              .read(selectedRoomIdsProvider.notifier)
              .select(spaceId: spaceId, roomId: roomId);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        }

        for (final (where, values) in [
          ('listed', const <String, Object>{}),
          ('pinned', pinnedTop),
        ]) {
          testWidgets('$where, with no call running', (tester) async {
            final c = await open(tester, kHomeSpaceId, values: values);
            expect(inRow, findsNothing);
            expect(onFace, findsNothing);
            await show(tester, c, kHomeSpaceId, _dm);
            expect(tester.widget<IconButton>(header).tooltip, 'Start a call');
            await click(tester, header);
            expect(joined(c), [_dm]);
          });
        }

        testWidgets('a running call shows on the pinned face and is joined '
            'there without opening the chat', (tester) async {
          startCall(_dm);
          final c = await open(tester, kHomeSpaceId, values: pinnedTop);
          // Its corner outside the avatar takes the click too.
          await tester.tapAt(
            tester.getBottomRight(onFace) - const Offset(5, 5),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump();
          expect(joined(c), [_dm]);
          expect(c.read(selectedRoomIdProvider), isNot(_dm));
        });

        testWidgets('a caller who hangs up during the question is not '
            'called back, and it says so', (tester) async {
          startCall(_dm);
          final c = await open(tester, kHomeSpaceId, values: pinnedTop);
          client.state(_dm, EventTypes.RoomPowerLevels, {
            'events': {kCallMemberEventType: 101},
            'users': {'@me:example.org': 100},
          });
          client.synced();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
          await click(tester, onFace);
          await tester.pump(const Duration(milliseconds: 300));
          client.state(
            _dm,
            kCallMemberEventType,
            {},
            stateKey: '_${_friend}_PHONE',
            sender: _friend,
          );
          client.synced();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
          expect(onFace, findsNothing);
          await click(tester, find.text('Enable & Join'));
          await tester.pump(const Duration(milliseconds: 300));
          expect(joined(c), isEmpty);
          expect(client.calls, isNot(contains(startsWith('state $_dm'))));
          expect(find.text('Call ended'), findsOneWidget);
          await tester.pump(const Duration(seconds: 10));
        });

        testWidgets('a running call shows in the list and the header', (
          tester,
        ) async {
          startCall(_dm);
          final c = await open(tester, kHomeSpaceId);
          expect(inRow, findsOneWidget);
          await show(tester, c, kHomeSpaceId, _dm);
          final button = tester.widget<IconButton>(header);
          expect(button.tooltip, 'Join the call in progress');
          expect((button.icon as Icon).color, AppPalettes.dark.voiceConnected);
        });

        testWidgets('our own membership, not withdrawn yet, is no call to '
            'join', (tester) async {
          client.device = 'DESKTOP';
          client.state(
            _dm,
            kCallMemberEventType,
            {
              'application': 'm.call',
              'call_id': '',
              'scope': 'm.room',
              'device_id': client.deviceID,
              'created_ts': DateTime.now().millisecondsSinceEpoch,
              'expires': const Duration(hours: 4).inMilliseconds,
            },
            stateKey: '_${client.userID}_${client.deviceID}',
          );
          final c = await open(tester, kHomeSpaceId, values: pinnedTop);
          expect(c.read(voiceParticipantsProvider(_dm)).items, hasLength(1));
          expect(onFace, findsNothing);
          await show(tester, c, kHomeSpaceId, _dm);
          expect(tester.widget<IconButton>(header).tooltip, 'Start a call');
        });

        testWidgets('the phone on a pinned face keeps its size in the '
            'slimmest room card', (tester) async {
          startCall(_dm);
          await open(
            tester,
            kHomeSpaceId,
            values: {
              ...pinnedTop,
              'shell_prefs_v1': jsonEncode({'roomCardWidth': 220.0}),
            },
          );
          expect(
            tester.getSize(find.byKey(const Key('top_dm_$_dm'))).width,
            lessThan(56),
          );
          expect(tester.getSize(onFace), const Size(24, 24));
        });

        testWidgets('so is a group chat', (tester) async {
          const group = '!grp:example.org';
          client.addRoom(group, name: 'Trio', members: [_friend]);
          client.state(group, kGroupChatType, {...kGroupChatContent});
          client.state(group, EventTypes.RoomPowerLevels, {
            'events': {kCallMemberEventType: 0},
          });
          final c = await open(tester, kHomeSpaceId);
          final row = find.byKey(const Key('room_tile_$group'));
          expect(row, findsOneWidget);
          expect(
            find.descendant(of: row, matching: find.byIcon(Icons.call)),
            findsNothing,
          );
          await show(tester, c, kHomeSpaceId, group);
          expect(find.byKey(const Key('chat_header_members')), findsOneWidget);
          await click(tester, header);
          expect(joined(c), [group]);
        });

        testWidgets('a room keeps its phone in the list', (tester) async {
          final c = await open(tester, kOtherRoomsId);
          expect(
            find.descendant(of: looseRow, matching: find.byIcon(Icons.call)),
            findsOneWidget,
          );
          await show(tester, c, kOtherRoomsId, _loose);
          expect(find.byKey(const Key('chat_header_more')), findsOneWidget);
          expect(header, findsNothing);
        });
      });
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

    testWidgets('a call keeps room for its tile in a low window', (
      tester,
    ) async {
      client.addRoom('!other:example.org', name: 'Second call');
      final calls = [
        client.getRoomById(_loose)!,
        client.getRoomById('!other:example.org')!,
      ];
      const size = Size(1440, 400);
      double card(WidgetTester tester) =>
          tester.getSize(find.byType(RoomCard)).height;

      await pump(
        tester,
        size: size,
        layout: AppLayout.informationRich,
        live: calls,
      );
      expect(card(tester), kMinRoomCardHeight);

      await tester.pumpWidget(const SizedBox());
      await pump(
        tester,
        size: size,
        layout: AppLayout.informationRich,
        call: _Call(),
        live: calls,
      );
      expect(
        card(tester),
        kMinRoomCardHeight + kCallTileHeight * kDefaultTextScale,
      );
      final tile = tester.getRect(find.byKey(const Key('call_tile')));
      expect(
        tile.height,
        lessThanOrEqualTo(kCallTileHeight * kDefaultTextScale),
      );
      expect(tester.getRect(find.byType(RoomCard)).bottom, tile.bottom);
    });

    for (final (scale, height) in [(kDefaultTextScale, 340.0), (1.5, 380.0)]) {
      testWidgets('a call leaves the account card whole at text size $scale', (
        tester,
      ) async {
        final size = Size(1440, height);
        await pump(
          tester,
          size: size,
          layout: AppLayout.informationRich,
          textScale: scale,
          call: _Call(),
          live: [client.getRoomById(_loose)!],
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byKey(const Key('user_card'))).bottom,
          lessThanOrEqualTo(size.height - kCardMargin),
        );
      });
    }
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
