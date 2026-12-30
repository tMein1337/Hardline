// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/group_chats.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/people/new_chat.dart';
import 'package:hardline/features/people/people_picker.dart';
import 'package:hardline/features/people/plain_chat.dart';
import 'package:hardline/features/people/starting_chats.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/features/spaces/widgets/create_room_dialog.dart';
import 'package:hardline/features/spaces/widgets/invite_people_dialog.dart';
import 'package:hardline/theme/app_theme_state.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:matrix/matrix.dart' as mx show Visibility;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!room:example.org';
const _dm = '!dm:example.org';
const _alice = '@alice:example.org';
const _bob = '@bob:example.org';
const _made = '!created1:example.org';

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_room, name: 'Lobby');
    client.member(_room, _alice, displayName: 'Alice');
    client.member(_room, _bob, displayName: 'Bob');
    client.addRoom(_dm, members: [_bob]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _bob: [_dm],
      },
    );
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
    String item = 'new_chat_message',
    double textScale = kDefaultTextScale,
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
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            textScale: textScale,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showNewChatMenu(context, spaceId: kHomeSpaceId),
                child: const Text('plus'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('plus'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(item)));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String userId) async {
    await tester.tap(find.byKey(Key('new_message_person_$userId')));
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pumpAndSettle();
  }

  bool canGo(WidgetTester tester) =>
      tester
          .widget<PickerGoButton>(find.byKey(const Key('new_message_go')))
          .onPressed !=
      null;

  testWidgets('the menu still creates a room', (tester) async {
    await open(tester, item: 'new_chat_room');
    expect(find.byType(CreateRoomDialog), findsOneWidget);
  });

  testWidgets('one person opens the direct chat there is', (tester) async {
    await open(tester);
    expect(canGo(tester), isFalse);
    await pick(tester, _bob);
    expect(find.text('New message'), findsOneWidget);
    expect(find.byKey(const Key('new_message_name')), findsNothing);
    expect(find.text('Open chat'), findsOneWidget);
    await go(tester);
    expect(find.byType(NewMessage), findsNothing);
    expect(container.read(selectedRoomIdProvider), _dm);
    expect(container.read(selectedSpaceIdProvider), kHomeSpaceId);
    expect(client.created, isEmpty);
  });

  testWidgets('two people make a private, encrypted group', (tester) async {
    await open(tester);
    await pick(tester, _bob);
    await pick(tester, _alice);
    expect(find.text('New group'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('new_message_name')),
      ' Raid night ',
    );
    await go(tester);

    final made = client.created.single;
    expect(made.name, 'Raid night');
    expect(made.visibility, mx.Visibility.private);
    expect(made.preset, CreateRoomPreset.privateChat);
    expect(made.initialState.map((event) => event.type), [
      EventTypes.Encryption,
      kGroupChatType,
    ]);
    // Everybody may invite and rename; removing people stays at the default.
    expect(made.powerLevels['invite'], 0);
    expect(made.powerLevels, isNot(contains('kick')));
    final events = made.powerLevels['events']! as Map<String, Object?>;
    expect(events[EventTypes.RoomName], 0);
    // The settings page edits name and topic together.
    expect(events[EventTypes.RoomTopic], 0);
    expect(events[EventTypes.RoomAvatar], 0);
    expect(made.powerLevels['notifications'], {'room': 0});
    expect(events[kGroupChatType], 100);

    expect(client.calls.take(3), [
      'create Raid night',
      'invite $_made $_bob',
      'invite $_made $_alice',
    ]);
    expect(find.byType(NewMessage), findsNothing);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(find.byType(InvitePeopleDialog), findsNothing);
  });

  testWidgets('a refused invitation keeps the group, to be tried again', (
    tester,
  ) async {
    client.refuseLines['invite $_made $_alice'] = FakeMatrixClient.forbidden();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await go(tester);
    expect(client.created.single.name, isNull);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(find.byType(InvitePeopleDialog), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    client.refuseLines.clear();
    client.calls.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(client.calls, ['invite $_made $_alice']);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('a group the server refuses keeps what was picked', (
    tester,
  ) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await go(tester);
    expect(find.byKey(const Key('new_message_error')), findsOneWidget);
    expect(find.byKey(const Key('new_message_picked_$_alice')), findsOneWidget);
    expect(canGo(tester), isTrue);
  });

  testWidgets('without encryption there is no group', (tester) async {
    client.canEncrypt = false;
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await go(tester);
    expect(find.byKey(const Key('new_message_error')), findsOneWidget);
    expect(client.created, isEmpty);
  });

  group('a homeserver that leaves the encryption out', () {
    const read = 'read $_made m.room.encryption';
    const encrypt = 'state $_made m.room.encryption';

    setUp(() => client.dropsEncryption = true);

    Future<void> make(WidgetTester tester) async {
      await open(tester);
      await pick(tester, _alice);
      await pick(tester, _bob);
      await tester.tap(find.byKey(const Key('new_message_go')));
      await tester.pump();
    }

    testWidgets('is asked for it before anybody is invited', (tester) async {
      await make(tester);
      await tester.pumpAndSettle();
      expect(client.calls.take(4), [
        'create',
        read,
        encrypt,
        'invite $_made $_alice',
      ]);
      expect(client.getRoomById(_made)!.encrypted, isTrue);
      expect(container.read(plainChatsProvider), isEmpty);
      expect(container.read(selectedRoomIdProvider), _made);
    });

    for (final code in ['M_FORBIDDEN', 'ORG_EXAMPLE_NO_ENCRYPTION']) {
      testWidgets('and refuses it gets a group that says so, $code', (
        tester,
      ) async {
        client.refuseLines[encrypt] = MatrixException.fromJson({
          'errcode': code,
        });
        await make(tester);
        await tester.pumpAndSettle();
        expect(
          client.calls,
          containsAllInOrder([
            'create',
            read,
            encrypt,
            'invite $_made $_alice',
            'invite $_made $_bob',
          ]),
        );
        expect(container.read(selectedRoomIdProvider), _made);
        expect(
          container
              .read(plainChatsProvider)[(account: client.me, roomId: _made)]
              ?.reason,
          PlainChatReason.homeserver,
        );
        expect(container.read(heldBackRoomsProvider), isEmpty);
      });
    }

    testWidgets('and refuses it because it is doing that itself is trusted', (
      tester,
    ) async {
      client.refuseLines[encrypt] = FakeMatrixClient.forbidden();
      await make(tester);
      await tester.pump(const Duration(seconds: 1));
      client.state(_made, EventTypes.Encryption, {
        'algorithm': 'm.megolm.v1.aes-sha2',
      });
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(container.read(plainChatsProvider), isEmpty);
      expect(container.read(selectedRoomIdProvider), _made);
    });

    testWidgets('and only says that it has it now, neither', (tester) async {
      client.holdState = true;
      await make(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(container.read(selectedRoomIdProvider), _made);
      expect(container.read(plainChatsProvider), hasLength(1));
      expect(container.read(heldBackRoomsProvider), isEmpty);
    });

    testWidgets('and says nothing sensible to reading it is not a refusal', (
      tester,
    ) async {
      client.refuseLines[read] = FakeMatrixClient.forbidden();
      await make(tester);
      await tester.pump(const Duration(seconds: 1));
      client.refuseLines.clear();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(client.getRoomById(_made)!.encrypted, isTrue);
      expect(container.read(plainChatsProvider), isEmpty);
    });

    testWidgets('and does not answer is asked again, then given up', (
      tester,
    ) async {
      client.refuseLines[read] = Exception('502');
      await make(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(client.calls.where((call) => call == read), hasLength(3));
      expect(client.calls, contains('leave $_made'));
      expect(container.read(heldBackRoomsProvider), {_made});
      expect(client.calls.where((call) => call.startsWith('invite')), isEmpty);
      expect(find.textContaining('Could not start a chat'), findsOneWidget);
    });
  });

  testWidgets('a group that sync brings before the answer is held back', (
    tester,
  ) async {
    client
      ..encryptionGate = Completer<void>()
      ..loseCreated = true;
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await go(tester);
    expect(find.byKey(const Key('new_message_error')), findsOneWidget);
    expect(container.read(heldBackRoomsProvider), {_made});
    // Making it has failed as far as anybody knows.
    expect(client.calls, containsAll(['leave $_made', 'forget $_made']));
    client.encryptionGate!.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(heldBackRoomsProvider), isEmpty);
  });

  testWidgets('a room without its marker yet is held back while one is made', (
    tester,
  ) async {
    const early = '!early:example.org';
    final gate = client.createGate = Completer<void>();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pump();
    client.addRoom(early, creator: client.me);
    client.synced();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(heldBackRoomsProvider), {early});
    gate.complete();
    await tester.pumpAndSettle();
    expect(container.read(heldBackRoomsProvider), isEmpty);
  });

  testWidgets('a lost group that never comes holds nothing back', (
    tester,
  ) async {
    const other = '!other:example.org';
    client.refuse['create'] = Exception('504');
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await go(tester);
    client.addRoom(other, creator: client.me);
    client.state(other, kGroupChatType, {...kGroupChatContent});
    client.synced();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(heldBackRoomsProvider), isEmpty);
  });

  testWidgets('an empty group that cannot be left is left later', (
    tester,
  ) async {
    const leave = 'leave $_made';
    client
      ..encryptionGate = Completer<void>()
      ..refuse['read'] = Exception('502')
      ..refuse['leave'] = Exception('502');
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(client.calls.where((call) => call == leave), hasLength(1));
    client.refuse.clear();
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(client.calls.where((call) => call == leave), hasLength(2));
    expect(client.calls.last, 'forget $_made');
  });

  testWidgets('a homeserver that wants a pause gets it', (tester) async {
    const read = 'read $_made m.room.encryption';
    client.refuseLines[read] = MatrixException.fromJson({
      'errcode': 'M_LIMIT_EXCEEDED',
      'error': 'Too Many Requests',
      'retry_after_ms': 25000,
    });
    client.dropsEncryption = true;
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pump(const Duration(seconds: 1));
    client.refuseLines.clear();
    await tester.pump(const Duration(seconds: 25));
    await tester.pumpAndSettle();
    expect(client.calls.where((call) => call == read), hasLength(2));
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('refused with the encryption, the group is made without', (
    tester,
  ) async {
    client
      ..refusesEncryptedRooms = true
      ..refuse['state'] = FakeMatrixClient.forbidden();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await go(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(client.getRoomById(_made)!.encrypted, isFalse);
    expect(container.read(plainChatsProvider), hasLength(1));
  });

  testWidgets('a group in use by then is not left later', (tester) async {
    client
      ..dropsEncryption = true
      ..refuse['read'] = Exception('502')
      ..refuse['leave'] = Exception('502');
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(container.read(heldBackRoomsProvider), {_made});
    client.refuse
      ..clear()
      ..['state'] = FakeMatrixClient.forbidden();
    client.calls.clear();
    client.getRoomById(_made)!.summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
      'm.invited_member_count': 1,
    });
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 2));
    expect(client.calls, isNot(contains('leave $_made')));
    expect(container.read(plainChatsProvider), hasLength(1));
    expect(container.read(heldBackRoomsProvider), isEmpty);
  });

  testWidgets('a group waits for sync to say that it is encrypted', (
    tester,
  ) async {
    client.encryptionGate = Completer<void>();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(client.calls, contains('invite $_made $_bob'));
    expect(container.read(selectedRoomIdProvider), isNot(_made));
    // However long that takes, nobody writes in it before.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(container.read(selectedRoomIdProvider), _made);
    expect(container.read(heldBackRoomsProvider), {_made});
    client.encryptionGate!.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(heldBackRoomsProvider), isEmpty);
  });

  testWidgets('too many invitations at once are waited out', (tester) async {
    client.refuseLines['invite $_made $_alice'] = MatrixException.fromJson({
      'errcode': 'M_LIMIT_EXCEEDED',
      'error': 'Too Many Requests',
      'retry_after_ms': 3000,
    });
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pump(const Duration(seconds: 1));
    client.refuseLines.clear();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(
      client.calls.where((call) => call == 'invite $_made $_alice').length,
      2,
    );
    expect(client.calls, contains('invite $_made $_bob'));
    expect(find.byType(InvitePeopleDialog), findsNothing);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('a refusal is reported when the dialog was dismissed', (
    tester,
  ) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    final gate = client.createGate = Completer<void>();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(NewMessage), findsNothing);
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Could not start a chat'), findsOneWidget);
    expect(find.text('plus'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets(
    'a group made after the dialog was dismissed waits to be opened',
    (tester) async {
      final gate = client.createGate = Completer<void>();
      await open(tester);
      await pick(tester, _alice);
      await pick(tester, _bob);
      await tester.tap(find.byKey(const Key('new_message_go')));
      await tester.pump();
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(selectedRoomIdProvider), isNot(_made));
      expect(find.text('Group created'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(selectedRoomIdProvider), _made);
      await tester.pump(const Duration(seconds: 30));
    },
  );

  testWidgets('a group is not opened in the account switched to meanwhile', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await open(tester);
    await pick(tester, _alice);
    await pick(tester, _bob);
    await tester.tap(find.byKey(const Key('new_message_go')));
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    container.updateOverrides([
      prefsProvider.overrideWithValue(container.read(prefsProvider)),
      clientProvider.overrideWithValue(FakeMatrixClient(me: '@other:x')),
    ]);
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(client.created, hasLength(1));
    expect(find.text('Group created'), findsNothing);
    expect(container.read(selectedRoomIdProvider), isNot(_made));
  });

  for (final refused in [false, true]) {
    testWidgets('something opened on top meanwhile leaves nothing stuck, '
        '${refused ? 'refused' : 'made'}', (tester) async {
      if (refused) client.refuse['create'] = FakeMatrixClient.forbidden();
      final gate = client.createGate = Completer<void>();
      await open(tester);
      await pick(tester, _alice);
      await pick(tester, _bob);
      await tester.tap(find.byKey(const Key('new_message_go')));
      await tester.pump();
      final above = find.text('above');
      unawaited(
        showDialog<void>(
          context: tester.element(find.text('plus')),
          builder: (_) => const Center(child: Text('above')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(above, findsOneWidget);
      Navigator.of(tester.element(above)).pop();
      await tester.pumpAndSettle();
      expect(find.byType(NewMessage), refused ? findsOneWidget : findsNothing);
      if (refused) expect(canGo(tester), isTrue);
    });
  }

  testWidgets('large text fits', (tester) async {
    await open(tester, textScale: 1.5);
    await pick(tester, _alice);
    await pick(tester, _bob);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a small phone keeps the list above the keyboard', (
    tester,
  ) async {
    debugPhoneLayoutEverywhere = true;
    addTearDown(() => debugPhoneLayoutEverywhere = false);
    for (final name in ['cleo', 'dan', 'eve', 'finn', 'gus']) {
      client.member(_room, '@$name:example.org', displayName: name);
    }
    await open(tester, size: const Size(360, 640));
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    for (final person in [_bob, _alice, '@cleo:example.org']) {
      await tester.dragUntilVisible(
        find.byKey(Key('new_message_person_$person')),
        find.byKey(const Key('new_message_people')),
        const Offset(0, -20),
      );
      await pick(tester, person);
    }
    final list = tester.getSize(find.byKey(const Key('new_message_people')));
    expect(list.height, greaterThan(80));
    expect(
      find.byKey(const Key('new_message_go')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const Key('new_message_name')), findsNothing);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new_message_name')), findsOneWidget);
  });

  testWidgets('people are found by typing and taken out again', (tester) async {
    client.member(_room, '@alison:example.org', displayName: 'Alison');
    client.member(_room, '@ice:example.org', displayName: 'Ice');
    await open(tester);
    final query = find.byKey(const Key('new_message_query'));
    await tester.enterText(query, 'alice');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new_message_person_$_bob')), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new_message_picked_$_alice')), findsOneWidget);
    expect(tester.widget<TextField>(query).controller!.text, isEmpty);

    // With something typed there is still somebody to pick.
    expect(canGo(tester), isTrue);
    await tester.enterText(query, 'bo');
    await tester.pumpAndSettle();
    expect(canGo(tester), isFalse);

    // Somebody else also matching is not added in passing.
    await tester.enterText(query, 'ali');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('new_message_picked_@alison:example.org')),
      findsNothing,
    );
    // A whole id is meant, also when it is part of another.
    await tester.enterText(query, '@ice:example.org');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final ice = find.byKey(const Key('new_message_picked_@ice:example.org'));
    expect(ice, findsOneWidget);
    await tester.tap(ice);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new_message_picked_$_alice')), findsNothing);
  });

  testWidgets('a stranger takes a whole user id, and never this account', (
    tester,
  ) async {
    await open(tester);
    final query = find.byKey(const Key('new_message_query'));
    for (final typed in ['zoe', client.me]) {
      await tester.enterText(query, typed);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new_message_nobody')), findsOneWidget);
    }
    await tester.enterText(query, '@zoe:example.net');
    await tester.pumpAndSettle();
    await pick(tester, '@zoe:example.net');
    expect(
      find.byKey(const Key('new_message_picked_@zoe:example.net')),
      findsOneWidget,
    );
  });

  testWidgets('on a phone it is a sheet with a full-width button', (
    tester,
  ) async {
    debugPhoneLayoutEverywhere = true;
    addTearDown(() => debugPhoneLayoutEverywhere = false);
    await open(tester, size: const Size(390, 844));
    expect(find.byType(BottomSheet), findsOneWidget);
    await pick(tester, _alice);
    await pick(tester, _bob);
    final button = tester.getSize(find.byKey(const Key('new_message_go')));
    expect(button.height, greaterThanOrEqualTo(48));
    expect(button.width, greaterThan(300));
    await go(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });
}
