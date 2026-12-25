// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/notifications/push_routes.dart';
import 'package:hardline/features/people/people_picker.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/rooms/room_members.dart';
import 'package:hardline/features/spaces/widgets/invite_people_dialog.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!room:example.org';
const _other = '!other:example.org';
const _alice = '@alice:example.org';
const _bob = '@bob:example.org';
const _carol = '@carol:example.org';
const _stranger = '@stranger:far.away';

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_room, name: 'Lobby', members: [_carol]);
    client.member(_room, _carol, displayName: 'Carol');
    client.addRoom(_other, members: [_alice, _bob]);
    client.member(_other, _alice, displayName: 'Alice');
    client.member(_other, _bob, displayName: 'Bob');
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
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
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => InvitePeopleDialog.show(
                  context,
                  roomId: _room,
                  roomName: 'Lobby',
                  isSpace: false,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    client.calls.clear();
  }

  Finder person(String userId) => find.byKey(Key('invite_person_$userId'));

  Future<void> pick(WidgetTester tester, String userId) async {
    await tester.tap(person(userId));
    await tester.pumpAndSettle();
  }

  Future<void> type(
    WidgetTester tester,
    String text, {
    bool enter = false,
  }) async {
    await tester.enterText(find.byKey(const Key('invite_query')), text);
    await tester.pump();
    if (enter) await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  // Not to its end: a notice would be gone again.
  Future<void> press(WidgetTester tester, Finder button) async {
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  final go = find.byKey(const Key('invite_go'));
  final dialog = find.byType(InvitePeopleDialog);

  Future<void> noticeGone(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 30));

  testWidgets('several people are invited at once', (tester) async {
    await open(tester);
    expect(tester.widget<PickerGoButton>(go).onPressed, isNull);
    await pick(tester, _bob);
    await pick(tester, _alice);
    expect(find.text('Invite 2 people'), findsOneWidget);
    await press(tester, go);

    expect(client.calls, ['invite $_room $_bob', 'invite $_room $_alice']);
    expect(dialog, findsNothing);
    expect(find.text('2 people invited'), findsOneWidget);
    await noticeGone(tester);
  });

  testWidgets('who is here already is said when looked for', (tester) async {
    await open(tester);
    expect(find.text('Carol'), findsNothing);
    await type(tester, 'car');
    expect(find.byKey(const Key('invite_here_$_carol')), findsOneWidget);
    expect(find.text('Already here'), findsOneWidget);
    expect(person(_carol), findsNothing);
  });

  testWidgets('Enter picks who the text can only mean, then invites', (
    tester,
  ) async {
    await open(tester);
    await type(tester, 'bob', enter: true);
    expect(client.calls, isEmpty);
    expect(find.byKey(const Key('invite_picked_$_bob')), findsOneWidget);
    await type(tester, '', enter: true);
    expect(client.calls, ['invite $_room $_bob']);
    await noticeGone(tester);
  });

  testWidgets('Enter does not take the one left over for the one meant', (
    tester,
  ) async {
    client.member(_room, '@alina:example.org', displayName: 'Alina');
    await open(tester);
    await type(tester, 'ali', enter: true);
    expect(find.byKey(const Key('invite_picked_$_alice')), findsNothing);
  });

  testWidgets('any user id and email address can be picked', (tester) async {
    await open(tester);
    await type(tester, _stranger, enter: true);
    await type(tester, 'dora@example.org');
    expect(person('dora@example.org'), findsOneWidget);
    await type(tester, 'nobody at all');
    expect(find.byKey(const Key('invite_nobody')), findsOneWidget);
    // Nobody typed is left out without a word.
    expect(tester.widget<PickerGoButton>(go).onPressed, isNull);
    await type(tester, '');
    await press(tester, go);
    expect(client.calls, ['invite $_room $_stranger']);
    await noticeGone(tester);
  });

  testWidgets('only the refused invitation stays, to be tried again', (
    tester,
  ) async {
    client.refuseLines['invite $_room $_bob'] = FakeMatrixClient.forbidden();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await press(tester, go);
    expect(find.byKey(const Key('invite_failed_$_bob')), findsOneWidget);
    expect(find.byKey(const Key('invite_failed_$_alice')), findsNothing);
    expect(find.text('You may not invite people here.'), findsOneWidget);
    expect(find.text('1 other person invited.'), findsOneWidget);

    client.refuseLines.clear();
    client.calls.clear();
    await press(tester, find.text('Try again'));
    expect(client.calls, ['invite $_room $_bob']);
    expect(dialog, findsNothing);
    expect(find.text('2 people invited'), findsOneWidget);
    await noticeGone(tester);
  });

  testWidgets('an email address that fails does not hold up the others', (
    tester,
  ) async {
    client.accountData['m.identity_server'] = BasicEvent(
      type: 'm.identity_server',
      content: {'base_url': null},
    );
    await open(tester);
    await type(tester, 'dora@example.org', enter: true);
    await pick(tester, _alice);
    await press(tester, go);
    expect(client.calls, ['invite $_room $_alice']);
    expect(
      find.byKey(const Key('invite_failed_dora@example.org')),
      findsOneWidget,
    );
    expect(find.text('1 other person invited.'), findsOneWidget);
  });

  testWidgets('a name after an @ counts who is here already', (tester) async {
    client.member(_room, '@xy1:example.org', displayName: 'Alina');
    await open(tester);
    await type(tester, '@ali');
    expect(find.text('Already here'), findsOneWidget);
    await type(tester, '@ali', enter: true);
    expect(find.byKey(const Key('invite_picked_$_alice')), findsNothing);
  });

  testWidgets('somebody who asked to join is found by name', (tester) async {
    client.member(
      _room,
      '@d123:far.away',
      displayName: 'Dora',
      membership: Membership.knock,
    );
    await open(tester);
    await type(tester, 'dora', enter: true);
    await press(tester, go);
    expect(client.calls, ['invite $_room @d123:far.away']);
    await noticeGone(tester);
  });

  testWidgets('somebody picked who turns out to be here is taken out', (
    tester,
  ) async {
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    client.member(_room, _alice, displayName: 'Alice');
    container.invalidate(roomMembersProvider(_room));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('invite_picked_$_alice')), findsNothing);
    expect(find.byKey(const Key('invite_picked_$_bob')), findsOneWidget);
  });

  testWidgets('something half typed is not lost to a notification', (
    tester,
  ) async {
    await open(tester);
    bool unsaved() => tester
        .widget<UnsavedInput>(
          find.descendant(of: dialog, matching: find.byType(UnsavedInput)),
        )
        .unsaved();
    expect(unsaved(), isFalse);
    await type(tester, '@stranger:far.aw');
    expect(unsaved(), isTrue);
  });

  testWidgets('somebody already here is not blamed on permissions', (
    tester,
  ) async {
    client.refuse['invite'] = FakeMatrixClient.forbidden(
      '$_stranger is already in the room.',
    );
    await open(tester);
    await type(tester, _stranger, enter: true);
    await press(tester, go);
    expect(find.text('Already here or invited.'), findsOneWidget);
  });

  testWidgets('dismissed meanwhile, a refusal is still reported', (
    tester,
  ) async {
    client.refuseLines['invite $_room $_alice'] = MatrixException.fromJson({
      'errcode': 'M_LIMIT_EXCEEDED',
      'error': 'Too Many Requests',
      'retry_after_ms': 3000,
    });
    client.refuseLines['invite $_room $_bob'] = FakeMatrixClient.forbidden();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(go);
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(dialog, findsNothing);

    client.refuseLines.remove('invite $_room $_alice');
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Not everybody could be invited.'), findsOneWidget);
    await press(tester, find.text('Open'));
    expect(find.byKey(const Key('invite_failed_$_bob')), findsOneWidget);
    expect(find.byKey(const Key('invite_failed_$_alice')), findsNothing);
    await noticeGone(tester);
  });

  testWidgets('on a phone it is a sheet', (tester) async {
    debugPhoneLayoutEverywhere = true;
    addTearDown(() => debugPhoneLayoutEverywhere = false);
    client.refuseLines['invite $_room $_bob'] = FakeMatrixClient.forbidden();
    await open(tester, size: const Size(360, 660));
    expect(find.byType(Dialog), findsNothing);
    await pick(tester, _bob);
    await press(tester, go);
    expect(find.byKey(const Key('invite_failed_$_bob')), findsOneWidget);
    await tester.tap(find.byKey(const Key('invite_done')));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  });
}
