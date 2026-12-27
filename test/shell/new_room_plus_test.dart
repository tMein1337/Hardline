// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/phone/phone_chats.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/rooms/directory/explore_rooms_card.dart';
import 'package:hardline/features/rooms/directory/room_directory.dart';
import 'package:hardline/features/shell/floating/floating_shell.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/features/spaces/widgets/create_room_dialog.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _space = '!space:example.org';

/// The plus above the room list: rooms only, spaces have the dock's.
void main() {
  late FakeMatrixClient client;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_space, name: 'Games', space: true);
  });

  group('plus above the rooms', () {
    const mine = '!mine:example.org';

    Future<void> pump(
      WidgetTester tester,
      String spaceId, {
      bool phone = false,
    }) async {
      debugPhoneLayoutEverywhere = phone;
      addTearDown(() => debugPhoneLayoutEverywhere = false);
      client.addRoom(
        mine,
        // Turns the text around: never shown as it is.
        name: 'Climb\u202Eing',
        space: true,
        levels: {client.userID!: 100},
      );
      tester.view.physicalSize = phone
          ? const Size(590, 844) // The test font is wide.
          : const Size(1440, 900);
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
            home: Scaffold(
              body: phone
                  ? const PhoneChatsTab()
                  : const FloatingShell(layout: AppLayout.simple),
            ),
          ),
        ),
      );
      ProviderScope.containerOf(
        tester.element(find.byType(Scaffold)),
      ).read(selectedSpaceIdProvider.notifier).select(spaceId);
      await tester.pumpAndSettle();
    }

    for (final phone in [false, true]) {
      final where = phone ? 'on a phone' : 'in the room card';
      final plus = find.byKey(Key(phone ? 'phone_new_room' : 'room_card_new'));

      testWidgets('$where makes a room in the space, or joins one', (
        tester,
      ) async {
        await pump(tester, mine, phone: phone);
        await tester.tap(plus);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('new_chat_message')), findsNothing);
        expect(find.text(l10n.createRoomInSpace('Climbing')), findsOneWidget);
        await tester.tap(find.byKey(const Key('new_chat_room')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<CreateRoomDialog>(find.byType(CreateRoomDialog))
              .parentSpaceId,
          mine,
        );
        await tester.tap(find.text(l10n.cancel));
        await tester.pumpAndSettle();

        await tester.tap(plus);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('new_chat_join')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ExploreRoomsCard>(find.byType(ExploreRoomsCard))
              .initialKind,
          DirectoryKind.rooms,
        );
      });

      testWidgets('$where: its menu works after the button has gone', (
        tester,
      ) async {
        await pump(tester, mine, phone: phone);
        await tester.tap(plus);
        await tester.pumpAndSettle();
        ProviderScope.containerOf(
          tester.element(find.byType(Scaffold)),
        ).read(selectedSpaceIdProvider.notifier).select(_space);
        await tester.pumpAndSettle();
        expect(plus, findsNothing);
        await tester.tap(find.byKey(const Key('new_chat_join')));
        await tester.pumpAndSettle();
        expect(find.byType(ExploreRoomsCard), findsOneWidget);
      });

      testWidgets('$where is not there without the right to add rooms', (
        tester,
      ) async {
        await pump(tester, _space, phone: phone);
        expect(plus, findsNothing);
      });

      testWidgets('$where offers a message too on Home', (tester) async {
        await pump(tester, kHomeSpaceId, phone: phone);
        await tester.tap(plus);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('new_chat_message')), findsOneWidget);
        expect(find.text(l10n.createRoomDetail), findsOneWidget);
        expect(find.byKey(const Key('new_chat_join')), findsOneWidget);
      });
    }

    testWidgets('joining from the phone\'s spaces sheet lists spaces', (
      tester,
    ) async {
      await pump(tester, _space, phone: true);
      await tester.tap(find.byKey(const Key('phone_space_name')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('phone_join_space')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ExploreRoomsCard>(find.byType(ExploreRoomsCard))
            .initialKind,
        DirectoryKind.spaces,
      );
    });
  });
}
