// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/group_chats.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/message_drafts.dart';
import 'package:hardline/features/people/person_actions.dart';
import 'package:hardline/features/people/plain_chat.dart';
import 'package:hardline/features/people/starting_chats.dart';
import 'package:hardline/features/phone/phone_call.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/phone/phone_shell.dart';
import 'package:hardline/features/shell/app_shortcuts.dart';
import 'package:hardline/features/shell/chat_windows.dart';
import 'package:hardline/features/shell/floating/dock_entries_provider.dart';
import 'package:hardline/features/shell/floating/floating_shell.dart';
import 'package:hardline/features/shell/recent_rooms.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _sofia = '@sofia:example.org';
const _lena = '@lena:example.org';
const _lenaRoom = '!lena:example.org';
const _made = '!created1:example.org';
final _id = startingChatId(_sofia);

const _view = Key('starting_chat');
const _field = Key('starting_chat_field');
const _tile = Key('starting_chat_tile_$_sofia');

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;

  setUp(() {
    client = FakeMatrixClient()..addRoom(_lenaRoom, members: [_lena]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _lena: [_lenaRoom],
      },
    );
  });

  Future<void> pump(WidgetTester tester, {bool phone = false}) async {
    debugPhoneLayoutEverywhere = phone;
    addTearDown(() => debugPhoneLayoutEverywhere = false);
    tester.view.physicalSize = phone
        ? const Size(390, 844)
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
                ? const PhoneShell()
                : const AppShortcuts(
                    child: FloatingShell(layout: AppLayout.simple),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
  }

  /// Not `pumpAndSettle`: the spinner never settles.
  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<String?> message(WidgetTester tester) => messagePerson(
    tester.element(find.byType(Scaffold).first),
    _sofia,
    name: 'Sofia',
  );

  /// An invite to a direct chat, from [_sofia].
  void invited(String theirs) {
    client.addRoom(theirs, membership: Membership.invite);
    client.state(
      theirs,
      EventTypes.RoomMember,
      {'membership': 'invite', 'is_direct': true},
      stateKey: client.userID!,
      sender: _sofia,
    );
    client.synced();
  }

  /// As the sync says once that has worked, although its answer was lost.
  void joined(String theirs, {int people = 2}) => client.getRoomById(theirs)!
    ..membership = Membership.join
    ..summary = RoomSummary.fromJson({'m.joined_member_count': people});

  RoomSummary withSofia() => RoomSummary.fromJson({
    'm.joined_member_count': 1,
    'm.invited_member_count': 1,
    'm.heroes': [_sofia],
  });

  testWidgets('opens at once, and goes on as the room with what was typed', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    final done = message(tester);
    await step(tester);

    expect(find.byKey(_view), findsOneWidget);
    expect(find.byKey(_tile), findsOneWidget);
    expect(find.text('Starting the chat…'), findsOneWidget);
    expect(container.read(selectedRoomIdProvider), _id);
    // Nothing is about a room that is not there.
    expect(container.read(activeRoomIdProvider), isNull);
    expect(container.read(recentRoomsProvider), isEmpty);

    // It can be typed in without a click, and Enter keeps the text.
    expect(
      tester.widget<TextField>(find.byKey(_field)).focusNode!.hasFocus,
      isTrue,
    );
    await tester.enterText(find.byKey(_field), 'Hey');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(container.read(messageDraftsProvider), {_id: 'Hey'});

    gate.complete();
    await step(tester);
    expect(await done, _made);
    expect(find.byKey(_view), findsNothing);
    expect(find.byKey(_tile), findsNothing);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(container.read(recentRoomsProvider), [_made]);
    expect(container.read(messageDraftsProvider), {_made: 'Hey'});
    final composer = tester.widget<TextField>(
      find.byKey(const Key('composer_field')),
    );
    expect(composer.controller!.text, 'Hey');
    expect(composer.focusNode!.hasFocus, isTrue);
    expect(client.directChats[_sofia], [_made]);
    expect(client.directChats[_lena], [_lenaRoom]);
  });

  testWidgets('is encrypted when the other side can read it', (tester) async {
    client.withKeys.add(_sofia);
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    expect(client.created.single.initialState.single.type, 'm.room.encryption');
    expect(client.created.single.preset, CreateRoomPreset.trustedPrivateChat);
  });

  testWidgets('does not open before the room is known to be encrypted', (
    tester,
  ) async {
    client.withKeys.add(_sofia);
    client.encryptionGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    expect(client.getRoomById(_made)!.membership, Membership.join);
    expect(container.read(selectedRoomIdProvider), _id);
    client.encryptionGate!.complete();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('says so when nobody tells whether the room is encrypted', (
    tester,
  ) async {
    client.withKeys.add(_sofia);
    client.encryptionGate = Completer<void>();
    client.refuse['read'] = FakeMatrixClient.forbidden();
    Future<void> fail() async {
      for (final seconds in [3, 3, 31]) {
        await tester.pump(Duration(seconds: seconds));
      }
      await step(tester);
    }

    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await fail();
    client.synced();
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    // Closed, it still is no room to write in.
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), isNull);
    unawaited(message(tester));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _id);
    await fail();
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    client.encryptionGate!.complete();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('a room that comes unencrypted after Close is not offered', (
    tester,
  ) async {
    client
      ..withKeys.add(_sofia)
      ..arrivalGate = Completer<void>()
      ..encryptionGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    expect(container.read(startingChatsProvider), isEmpty);
    client.arrivalGate!.complete();
    await step(tester);
    expect(container.read(startingRoomsProvider), contains(_made));
    client.encryptionGate!.complete();
    await step(tester);
    expect(container.read(startingRoomsProvider), isEmpty);
  });

  testWidgets('holds back a room made after its chat was closed', (
    tester,
  ) async {
    client
      ..withKeys.add(_sofia)
      ..createGate = Completer<void>()
      ..encryptionGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.createGate!.complete();
    await step(tester);
    expect(container.read(startingRoomsProvider), contains(_made));
    client.encryptionGate!.complete();
    await step(tester);
    expect(container.read(startingRoomsProvider), isEmpty);
  });

  testWidgets('holds back a lost room that comes unencrypted after Close', (
    tester,
  ) async {
    client
      ..withKeys.add(_sofia)
      ..loseCreated = true
      ..arrivalGate = Completer<void>()
      ..encryptionGate = Completer<void>()
      ..refuse['read'] = MatrixException.fromJson({'errcode': 'M_NOT_FOUND'});
    await pump(tester);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.arrivalGate!.complete();
    await step(tester);
    client.synced();
    await step(tester);
    // Found, encrypted after all, and only then an ordinary chat.
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(container.read(startingRoomsProvider), isEmpty);
    expect(client.directChats[_sofia], [_made]);
  });

  testWidgets('does not ask for encryption over and over', (tester) async {
    client
      ..withKeys.add(_sofia)
      ..loseCreated = true
      ..encryptionGate = Completer<void>()
      ..refuse['read'] = MatrixException.fromJson({'errcode': 'M_NOT_FOUND'})
      ..refuse['state'] = MatrixException.fromJson({
        'errcode': 'M_LIMIT_EXCEEDED',
      });
    await pump(tester);
    await message(tester);
    await step(tester);
    client.synced();
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    expect(
      client.calls.where((call) => call.startsWith('state ')),
      hasLength(1),
    );
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    expect(container.read(startingRoomsProvider), contains(_made));
  });

  testWidgets('holds back a room that comes before the answer', (tester) async {
    const early = '!early:example.org';
    client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.addRoom(early, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(container.read(startingRoomsProvider), contains(early));
    client.createGate!.complete();
    await step(tester);
    expect(container.read(startingRoomsProvider), isEmpty);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  for (final refused in [false, true]) {
    testWidgets('makes up for encryption the homeserver left out'
        '${refused ? ', unless it will not have it' : ''}', (tester) async {
      client
        ..withKeys.add(_sofia)
        ..encryptionGate = Completer<void>()
        ..refuse['read'] = MatrixException.fromJson({'errcode': 'M_NOT_FOUND'});
      if (refused) client.refuse['state'] = FakeMatrixClient.forbidden();
      await pump(tester);
      unawaited(message(tester));
      await step(tester);
      client.synced();
      await step(tester);
      expect(container.read(selectedRoomIdProvider), _made);
      expect(client.getRoomById(_made)!.encrypted, !refused);
      expect(
        find.text('Your homeserver does not allow it.'),
        refused ? findsOneWidget : findsNothing,
      );
      client.synced();
      await step(tester);
      expect(container.read(startingChatsProvider), isEmpty);
    });
  }

  testWidgets('Close keeps a room held back that came before the answer', (
    tester,
  ) async {
    const early = '!early:example.org';
    client.refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.addRoom(early, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    client.joinedOnServer = [early];
    // Trying again does not let go of it.
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await tester.pump();
    expect(container.read(startingRoomsProvider), contains(early));
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), isNull);
    expect(container.read(startingRoomsProvider), contains(early));
    // But not for good, unless it was written in since.
    final starting = container.read(startingChatsProvider.notifier);
    DateTime later() => DateTime.now().add(const Duration(minutes: 6));
    container.read(messageDraftsProvider.notifier).set(_id, 'Hey');
    starting.clock = later;
    client.synced();
    await step(tester);
    expect(container.read(messageDraftsProvider), {_id: 'Hey'});
    starting
      ..clock = DateTime.now
      ..dismiss(container.read(startingChatsProvider).single)
      ..clock = later;
    client.synced();
    await step(tester);
    expect(container.read(startingChatsProvider), isEmpty);
  });

  testWidgets('holds back the rooms of two chats made at once', (tester) async {
    client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    unawaited(
      container.read(startingChatsProvider.notifier).start('@tom:example.org'),
    );
    await step(tester);
    for (final id in ['!one:example.org', '!two:example.org']) {
      client.addRoom(id, creator: client.me).summary = RoomSummary.fromJson({
        'm.joined_member_count': 1,
      });
    }
    client.synced();
    await step(tester);
    expect(
      container.read(startingRoomsProvider).keys,
      unorderedEquals(['!one:example.org', '!two:example.org']),
    );
    client.createGate!.complete();
    await step(tester);
  });

  testWidgets("does not hold back another person's room", (tester) async {
    client.refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.addRoom('!lenas:example.org', creator: client.me).summary =
        RoomSummary.fromJson({'m.joined_member_count': 1});
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _lena: [_lenaRoom, '!lenas:example.org'],
      },
    );
    client.synced();
    await step(tester);
    expect(container.read(startingRoomsProvider), isEmpty);
  });

  testWidgets('waits when the homeserver encrypts by itself', (tester) async {
    // Has the homeserver say so before the sync does.
    client.encryptionGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    expect(client.created.single.initialState, isEmpty);
    expect(container.read(selectedRoomIdProvider), _id);
    client.state(_made, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    // Nobody could read it, which is not the same as not encrypted.
    expect(
      find.text('Sofia has no device that can read encrypted messages.'),
      findsOneWidget,
    );
    expect(find.text('This chat is not encrypted'), findsNothing);
  });

  testWidgets('does not forget that when tried again', (tester) async {
    client.encryptionGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    client.refuse['read'] = FakeMatrixClient.forbidden();
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    // Still not a room to write in.
    expect(container.read(selectedRoomIdProvider), _id);
    client.state(_made, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.synced();
    await step(tester);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    expect(container.read(selectedRoomIdProvider), _made);
    expect(container.read(startingRoomsProvider), isEmpty);
  });

  testWidgets('does not take silence for an unencrypted room', (tester) async {
    // A homeserver that takes longer than anybody waits, then does not say.
    client.readGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(selectedRoomIdProvider), _id);
    expect(container.read(startingRoomsProvider), contains(_made));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    // Not asked again at every sync, and held back all the while.
    final asked = client.calls.where((call) => call.startsWith('read '));
    final before = asked.length;
    client.synced();
    await step(tester);
    expect(asked, hasLength(before));
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    expect(container.read(startingRoomsProvider), contains(_made));
    // It answers again: not encrypted, so the chat opens and says so.
    client.readGate!.complete();
    unawaited(message(tester));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(container.read(startingRoomsProvider), isEmpty);
    expect(find.byKey(const Key('plain_chat_note')), findsOneWidget);
  });

  testWidgets('waits for a slow homeserver to say it is not encrypted', (
    tester,
  ) async {
    client.readGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 20));
    expect(container.read(selectedRoomIdProvider), _id);
    client.readGate!.complete();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(find.byKey(const Key('plain_chat_note')), findsOneWidget);
  });

  testWidgets('a late answer does not hold back a chat already open', (
    tester,
  ) async {
    client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    client
        .addRoom(_made, creator: client.me, members: [_sofia])
        .summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
      'm.invited_member_count': 1,
      'm.heroes': [_sofia],
    });
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    client
      ..readGate = Completer<void>()
      ..createGate!.complete();
    await step(tester);
    expect(client.created, hasLength(1));
    expect(container.read(startingRoomsProvider), isEmpty);
    client.readGate!.complete();
    await step(tester);
  });

  testWidgets('a late answer does not hold back a room asked about', (
    tester,
  ) async {
    client.createGate = Completer<void>();
    // It is not filed yet when the answer comes.
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    client.addRoom(_made, creator: client.me, members: [_sofia]).summary =
        withSofia();
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _id);
    client
      ..readGate = Completer<void>()
      ..createGate!.complete();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    client.readGate!.complete();
    await step(tester);
  });

  testWidgets('learns of a device they have by the time it is tried again', (
    tester,
  ) async {
    client.encryptionGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    client.withKeys.add(_sofia);
    client.state(_made, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(client.userDeviceKeys[_sofia]?.deviceKeys, isNotEmpty);
  });

  testWidgets('asks about a lost room that was not asked for encrypted', (
    tester,
  ) async {
    client.createGate = Completer<void>();
    client.loseCreated = true;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    // Not one that may be about anything.
    client.addRoom('!mine:example.org', creator: client.me).summary =
        RoomSummary.fromJson({'m.joined_member_count': 1});
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    client.readGate = Completer<void>();
    client
            .addRoom('!lost:example.org', creator: client.me, members: [_sofia])
            .summary =
        withSofia();
    client.synced();
    await step(tester);
    expect(
      container.read(heldBackRoomsProvider),
      contains('!lost:example.org'),
    );
    client.readGate!.complete();
    await step(tester);
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(container.read(startingChatsProvider), isEmpty);
  });

  for (final sealed in [false, true]) {
    testWidgets(
      'a room nobody says anything about stays in the list, held back '
      'and asked about, once the chat goes on in another'
      '${sealed ? ', and is encrypted if it was to be' : ''}',
      (tester) async {
        if (sealed) {
          client
            ..withKeys.add(_sofia)
            ..encryptionGate = Completer<void>();
        }
        // Not filed, it is what was made for her last.
        client.refuse['account-data'] = FakeMatrixClient.forbidden();
        const other = '!other:example.org';
        client.readGate = Completer<void>();
        await pump(tester);
        unawaited(message(tester));
        await step(tester);
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(seconds: 5));
        }
        await step(tester);
        expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
        // Made on another device, and encrypted.
        client.addRoom(other, members: [_sofia]);
        client.state(other, EventTypes.Encryption, {
          'algorithm': 'm.megolm.v1.aes-sha2',
        });
        client.withKeys.add(_sofia);
        client.accountData['m.direct'] = BasicEvent(
          type: 'm.direct',
          content: {
            _lena: [_lenaRoom],
            _sofia: [other],
          },
        );
        client.synced();
        await step(tester);
        await tester.pump(const Duration(seconds: 6));
        await step(tester);
        client.synced();
        await step(tester);
        expect(container.read(selectedRoomIdProvider), other);
        expect(container.read(startingRoomsProvider), isEmpty);
        expect(container.read(heldBackRoomsProvider), {_made});
        // Writing to her goes on there as well.
        expect(await message(tester), other);
        // Asked again by itself, after a while.
        client.readGate!.complete();
        if (sealed) {
          client.encryptionGate = null;
        }
        client.synced();
        await step(tester);
        expect(container.read(heldBackRoomsProvider), {_made});
        container.read(startingChatsProvider.notifier).clock = () =>
            DateTime.now().add(const Duration(minutes: 3));
        client.synced();
        await step(tester);
        expect(container.read(heldBackRoomsProvider), isEmpty);
        expect(client.getRoomById(_made)!.encrypted, sealed);
        expect(await message(tester), other);
      },
    );
  }

  testWidgets('an answer that comes while trying again is not forgotten', (
    tester,
  ) async {
    const other = '!other:example.org';
    void elsewhere(Membership membership) {
      client.addRoom(other, members: [_sofia], membership: membership);
      client.state(other, EventTypes.Encryption, {
        'algorithm': 'm.megolm.v1.aes-sha2',
      });
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          _sofia: [if (membership == Membership.join) other],
        },
      );
      client.synced();
    }

    Future<void> wait(int seconds) async {
      for (var i = 0; i < seconds; i += 5) {
        await tester.pump(const Duration(seconds: 5));
      }
      await step(tester);
    }

    client
      ..refuse['read'] = FakeMatrixClient.forbidden()
      ..refuse['account-data'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await wait(40);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    elsewhere(Membership.join);
    await step(tester);
    await wait(10);
    expect(container.read(heldBackRoomsProvider), {_made});
    // Asked again by itself, which takes a while, and left the other room.
    client.refuse.remove('read');
    client.readGate = Completer<void>();
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    client.synced();
    await step(tester);
    final gate = client.readGate!;
    client
      ..readGate = null
      ..refuse['read'] = FakeMatrixClient.forbidden();
    elsewhere(Membership.leave);
    await step(tester);
    unawaited(message(tester));
    await step(tester);
    await wait(10);
    client.refuse.remove('read');
    gate.complete();
    await wait(40);
    expect(container.read(selectedRoomIdProvider), _made);
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(container.read(startingChatsProvider), isEmpty);
  });

  testWidgets('encrypts a room of its own before its state says whose it is', (
    tester,
  ) async {
    client
      ..withKeys.add(_sofia)
      ..encryptionGate = Completer<void>()
      ..readGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final states = client.getRoomById(_made)!.states;
    expect(states.remove(EventTypes.RoomCreate), isNotNull);
    // Left out by the homeserver.
    client
      ..encryptionGate = null
      ..readGate!.complete();
    await step(tester);
    client.synced();
    await step(tester);
    expect(client.calls.where((c) => c.startsWith('state ')), hasLength(1));
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('remembers that a room was to be encrypted while its state is '
      'yet to come', (tester) async {
    client
      ..withKeys.add(_sofia)
      ..encryptionGate = Completer<void>()
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final states = client.getRoomById(_made)!.states;
    final create = states.remove(EventTypes.RoomCreate)!;
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    states[EventTypes.RoomCreate] = create;
    client
      ..encryptionGate = null
      ..refuse.remove('read');
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    client.synced();
    await step(tester);
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('a lost room does not lock the chat in use', (tester) async {
    const theirs = '!theirs:example.org';
    const lost = '!lost:example.org';
    client
      ..createGate = Completer<void>()
      ..loseCreated = true;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.addRoom(theirs, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    client.synced();
    await step(tester);
    client.readGate = Completer<void>();
    client.addRoom(lost, creator: client.me, members: [_sofia]).summary =
        withSofia();
    client.synced();
    await step(tester);
    expect(container.read(startingChatsProvider), isEmpty);
    expect(container.read(heldBackRoomsProvider), {lost});
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {lost});
    client.readGate!.complete();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    // Filed with the others, but it is not where to write to her.
    expect(client.directChats[_sofia], [theirs, lost]);
    void last(String roomId, int year, {String type = EventTypes.Message}) =>
        client.getRoomById(roomId)!.lastEvent = Event(
          type: type,
          content: {'msgtype': 'm.text', 'body': 'Hey'},
          eventId: '\$$year',
          senderId: client.me,
          originServerTs: DateTime(year),
          room: client.getRoomById(roomId)!,
        );
    last(lost, 2100, type: EventTypes.refreshingLastEvent);
    expect(client.getDirectChatFromUserId(_sofia), lost);
    expect(await message(tester), theirs);
    // Of the others, the one used last.
    const old = '!old:example.org';
    client.addRoom(old, members: [_sofia]);
    last(theirs, 2099);
    void direct(List<String> rooms) => client.accountData['m.direct'] =
        BasicEvent(type: 'm.direct', content: {_sofia: rooms});
    direct([old, theirs, lost]);
    expect(await message(tester), theirs);
    // Without another, it is as good as any.
    direct([lost]);
    expect(await message(tester), lost);
    // Used, it is a chat like the others.
    client.state(lost, kCallMemberEventType, {}, stateKey: client.me);
    client.synced();
    await step(tester);
    direct([old, lost]);
    expect(await message(tester), lost);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Close keeps a lost room held back while it is asked about', (
    tester,
  ) async {
    client.refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.readGate = Completer<void>();
    client.addRoom(_made, creator: client.me, members: [_sofia]).summary =
        withSofia();
    client.synced();
    await step(tester);
    client.synced();
    await step(tester);
    container
        .read(startingChatsProvider.notifier)
        .dismiss(container.read(startingChatsProvider).single);
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {_made});
    client.readGate!.complete();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
  });

  for (final filed in [true, false]) {
    testWidgets('goes on in another room when nobody says anything about the '
        'one made${filed ? '' : ', which could not be filed'}', (tester) async {
      const other = '!other:example.org';
      client.refuse['read'] = FakeMatrixClient.forbidden();
      if (!filed) client.refuse['account-data'] = FakeMatrixClient.forbidden();
      await pump(tester);
      unawaited(message(tester));
      await step(tester);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 5));
      }
      await step(tester);
      expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
      client.refuse.remove('read');
      client.addRoom(other, members: [_sofia]);
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          _sofia: [if (filed) _made, other],
        },
      );
      client.synced();
      await step(tester);
      await tester.pump(const Duration(seconds: 6));
      await step(tester);
      expect(container.read(selectedRoomIdProvider), other);
      // Before any other sync.
      expect(await message(tester), other);
    });
  }

  testWidgets('asks about a lost room even if it is written in', (
    tester,
  ) async {
    client.refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.readGate = Completer<void>();
    final room = client.addRoom(_made, creator: client.me, members: [_sofia])
      ..summary = withSofia();
    // From a client that does not encrypt, whatever the room says.
    room.lastEvent = Event(
      type: EventTypes.Message,
      content: {'msgtype': 'm.text', 'body': 'Hey'},
      eventId: r'$1',
      senderId: _sofia,
      originServerTs: DateTime(2100),
      room: room,
    );
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {_made});
    client.readGate!.complete();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(client.directChats[_sofia], [_made]);
  });

  testWidgets('nor when nobody said anything about it first', (tester) async {
    const theirs = '!theirs:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final room = client.addRoom(_made, creator: client.me, members: [_sofia])
      ..summary = withSofia();
    client.synced();
    await step(tester);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(heldBackRoomsProvider), {_made});
    client.refuse.remove('read');
    client.addRoom(theirs, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    client.synced();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
    }
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(client.calls.where((c) => c.startsWith('state ')), isEmpty);
    expect(room.encrypted, isFalse);
  });

  testWidgets('holds back an invite joined while the chat goes on elsewhere', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    const other = '!other:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(theirs);
    await message(tester);
    await step(tester);
    client.readGate = Completer<void>();
    client.addRoom(other, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [other],
      },
    );
    client.synced();
    await step(tester);
    joined(theirs);
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {other, theirs});
    client.readGate!.complete();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(container.read(selectedRoomIdProvider), other);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('nor another one of ours the chat goes on in', (tester) async {
    const mine = '!mine:example.org';
    client
      ..withKeys.add(_sofia)
      ..encryptionGate = Completer<void>()
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    client
      ..encryptionGate = null
      ..refuse.remove('read');
    final room = client.addRoom(mine, creator: client.me, members: [_sofia])
      ..summary = withSofia();
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [mine],
      },
    );
    client.synced();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(container.read(selectedRoomIdProvider), mine);
    expect(room.encrypted, isFalse);
    expect(client.calls.where((c) => c.startsWith('state $mine')), isEmpty);
  });

  testWidgets('asks about an invite joined beside a chat that failed', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(theirs);
    for (var i = 0; i < 2; i++) {
      await message(tester);
      await step(tester);
    }
    client.refuse['read'] = FakeMatrixClient.forbidden();
    unawaited(message(tester));
    await step(tester);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    joined(theirs);
    client.synced();
    await step(tester);
    // Listed, as the chat in the list is about the other one.
    expect(container.read(heldBackRoomsProvider), {_made, theirs});
    expect(container.read(startingRoomsProvider).keys, [_made]);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    client.refuse.remove('read');
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
    }
    expect(container.read(heldBackRoomsProvider), isNot(contains(theirs)));
    await tester.pump(const Duration(seconds: 6));
    expect(container.read(selectedRoomIdProvider), theirs);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('holds back an invite joined while another room is made', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(theirs);
    for (var i = 0; i < 2; i++) {
      await message(tester);
      await step(tester);
    }
    client
      ..createGate = Completer<void>()
      ..arrivalGate = Completer<void>()
      ..readGate = Completer<void>();
    unawaited(message(tester));
    await step(tester);
    joined(theirs);
    client.synced();
    await step(tester);
    client.createGate!.complete();
    await step(tester);
    // Before any other sync.
    expect(container.read(heldBackRoomsProvider), contains(theirs));
    client.readGate!.complete();
    client.arrivalGate!.complete();
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
    }
    await tester.pump(const Duration(seconds: 6));
    expect(container.read(heldBackRoomsProvider), isEmpty);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('encrypts a set aside room the answer names after all', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    client
      ..withKeys.add(_sofia)
      ..createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.addRoom(theirs, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    // Its invite is yet to come.
    final room = client.addRoom(_made, creator: client.me)
      ..summary = RoomSummary.fromJson({'m.joined_member_count': 1});
    client.synced();
    await step(tester);
    expect(container.read(startingChatsProvider), isEmpty);
    expect(container.read(heldBackRoomsProvider), {_made});
    room.summary = withSofia();
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
    }
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(room.encrypted, isFalse);
    // Left out of it by the homeserver.
    client
      ..encryptionGate = Completer<void>()
      ..refuse['read'] = MatrixException.fromJson({'errcode': 'M_NOT_FOUND'})
      ..createGate!.complete();
    await step(tester);
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
    }
    await tester.pump(const Duration(seconds: 6));
    expect(client.calls.where((c) => c.startsWith('state $_made')), isNotEmpty);
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(await message(tester), theirs);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a stale answer does not undo what the sync has said', (
    tester,
  ) async {
    client
      ..withKeys.add(_sofia)
      ..keysGate = Completer<void>()
      ..encryptionGate = Completer<void>()
      ..readGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.staleRead = true;
    client.encryptionGate!.complete();
    await step(tester);
    client.readGate!.complete();
    await step(tester);
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    // Still learning who to encrypt for.
    expect(container.read(selectedRoomIdProvider), _id);
    expect(container.read(plainChatsProvider), isEmpty);
    client.keysGate!.complete();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('a group joined late is not the chat with one of them', (
    tester,
  ) async {
    const group = '!group:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(group);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.refuse['read'] = FakeMatrixClient.forbidden();
    client.getRoomById(group)!.membership = Membership.join;
    client.synced();
    await step(tester);
    client.getRoomById(group)!.summary = RoomSummary.fromJson({
      'm.joined_member_count': 5,
    });
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    client.synced();
    await step(tester);
    // No chat with her, but still a room to ask about.
    expect(container.read(startingChatsProvider), isEmpty);
    expect(container.read(heldBackRoomsProvider), {group});
    // Nor after a restart, when only that list is left.
    expect(client.directChats[_sofia], isNull);
    client.refuse.remove('read');
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(container.read(startingChatsProvider), isEmpty);
    expect(await message(tester), _made);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a bot that joins later does not make their chat a group', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    await pump(tester);
    invited(theirs);
    final opened = message(tester);
    await step(tester);
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
    }
    expect(await opened, theirs);
    joined(theirs, people: 3);
    client.synced();
    await step(tester);
    expect(await message(tester), theirs);
    expect(client.created, isEmpty);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a held back group is not hidden behind a chat that failed', (
    tester,
  ) async {
    const group = '!group:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(group);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.refuse['read'] = FakeMatrixClient.forbidden();
    client.getRoomById(group)!.membership = Membership.join;
    client.synced();
    await step(tester);
    joined(group, people: 5);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    client.synced();
    await step(tester);
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await message(tester);
    await step(tester);
    expect(container.read(startingChatsProvider).single.roomId, isNull);
    expect(container.read(heldBackRoomsProvider), {group});
    expect(container.read(startingRoomsProvider), isEmpty);
    // And asked about all the same.
    client.refuse.remove('read');
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('still encrypts the lost room once the person has left it', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    client
      ..withKeys.add(_sofia)
      ..encryptionGate = Completer<void>()
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final room = client.addRoom(lost, creator: client.me)
      ..summary = withSofia();
    client.synced();
    await step(tester);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(startingChatsProvider).single.roomId, lost);
    room.summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
      'm.invited_member_count': 0,
    });
    client.refuse['read'] = MatrixException.fromJson({
      'errcode': 'M_NOT_FOUND',
    });
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    client.synced();
    await step(tester);
    expect(room.encrypted, isTrue);
    await tester.pump(const Duration(seconds: 6));
  });

  for (final (encrypted, away) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets('a chat goes on without the room that is a group'
        '${encrypted ? ', which is encrypted' : ''}'
        '${away ? ', with another room open' : ''}', (tester) async {
      const group = '!group:example.org';
      client.refuse['read'] = FakeMatrixClient.forbidden();
      await pump(tester);
      invited(group);
      client.joinGate = Completer<void>();
      unawaited(message(tester));
      await step(tester);
      // Not counted yet.
      client.getRoomById(group)!.membership = Membership.join;
      client.refuse['join'] = MatrixException.fromJson({
        'errcode': 'M_UNKNOWN',
      });
      client.joinGate!.complete();
      for (var i = 0; i < 10; i++) {
        client.synced();
        await tester.pump(const Duration(seconds: 5));
      }
      expect(container.read(startingChatsProvider).single.roomId, group);
      expect(client.directChats[_sofia], isNull);
      if (away) {
        container.read(splitViewProvider.notifier).replace(_id, _lenaRoom);
      } else {
        container.read(messageDraftsProvider.notifier).set(_id, 'Only for you');
      }
      client.refuse.remove('read');
      joined(group, people: 5);
      if (encrypted) {
        client.state(group, EventTypes.Encryption, {
          'algorithm': 'm.megolm.v1.aes-sha2',
        });
      }
      client.synced();
      for (var i = 0; i < 3; i++) {
        await step(tester);
        client.synced();
      }
      await tester.pump(const Duration(seconds: 6));
      expect(container.read(startingChatsProvider), isEmpty);
      expect(container.read(selectedRoomIdProvider), away ? _lenaRoom : _made);
      expect(container.read(messageDraftsProvider), {
        if (!away) _made: 'Only for you',
      });
      expect(client.directChats[_sofia], [_made]);
      await tester.pump(const Duration(seconds: 6));
    });
  }

  testWidgets('a group joined late is not filed beside their chat', (
    tester,
  ) async {
    const group = '!group:example.org';
    const theirs = '!theirs:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(group);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.addRoom(theirs, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    client.getRoomById(group)!.membership = Membership.join;
    client.synced();
    await step(tester);
    joined(group, people: 5);
    client.synced();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(client.directChats[_sofia], [theirs]);
    expect(await message(tester), theirs);
  });

  testWidgets('a room with a bridge bot is their chat once it is filed so', (
    tester,
  ) async {
    const portal = '!portal:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(portal);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    joined(portal, people: 3);
    client.synced();
    await step(tester);
    // By the bridge.
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [portal],
      },
    );
    client.synced();
    await step(tester);
    expect(await message(tester), portal);
    expect(client.created, isEmpty);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('holds a lost room back when its chat goes on in another', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    const theirs = '!theirs:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    // Its invite is yet to come.
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {lost});
    client.addRoom(theirs, members: [_sofia]);
    client.state(theirs, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    client.synced();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(container.read(selectedRoomIdProvider), theirs);
    expect(container.read(heldBackRoomsProvider), {lost});
    client.refuse['read'] = MatrixException.fromJson({
      'errcode': 'M_NOT_FOUND',
    });
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    for (var i = 0; i < 8; i++) {
      client.synced();
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(client.getRoomById(lost)!.encrypted, isFalse);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('holds a lost room back while its chat waits for another', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    const theirs = '!theirs:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    client.addRoom(theirs, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    // Not known to be encrypted, which takes a few syncs.
    client.keysGate = Completer<void>();
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
      expect(container.read(heldBackRoomsProvider), contains(lost));
    }
    client.state(theirs, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.keysGate!.complete();
    for (var i = 0; i < 8; i++) {
      client.synced();
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(selectedRoomIdProvider), theirs);
    expect(container.read(heldBackRoomsProvider), {lost});
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('holds a lost room back when a later try has made another', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client
      ..joinedOnServer = [lost]
      ..refuse['read'] = FakeMatrixClient.forbidden();
    client.synced();
    await step(tester);
    client.refuse.remove('create');
    for (var tries = 0; tries < 2; tries++) {
      await tester.tap(find.byKey(const Key('starting_chat_retry')));
      await step(tester);
      await tester.pump(const Duration(seconds: 31));
      await step(tester);
    }
    client.state(_made, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    for (var i = 0; i < 8; i++) {
      client.synced();
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(selectedRoomIdProvider), _made);
    expect(container.read(heldBackRoomsProvider), {lost});
    // It may be somebody else's, and is not where to write to her instead.
    client.getRoomById(_made)!.membership = Membership.leave;
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {lost});
    expect(container.read(startingChatsProvider), isEmpty);
    expect(client.directChats[_sofia], isNot(contains(lost)));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('holds a lost room back when their invite is joined after all', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    const theirs = '!theirs:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'})
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    invited(theirs);
    for (var i = 0; i < 3; i++) {
      await message(tester);
      await step(tester);
    }
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {lost});
    joined(theirs);
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
      expect(container.read(heldBackRoomsProvider), {lost, theirs});
    }
    client.state(theirs, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    // Not made to the end yet, so no answer to go by.
    client.refuse['read'] = MatrixException.fromJson({
      'errcode': 'M_NOT_FOUND',
    });
    for (var i = 0; i < 8; i++) {
      client.synced();
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(selectedRoomIdProvider), theirs);
    expect(container.read(heldBackRoomsProvider), {lost});
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('holds back all rooms that may be lost ones', (tester) async {
    const first = '!first:example.org';
    const second = '!second:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.addRoom(first, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client
      ..joinedOnServer = [first]
      ..synced();
    await step(tester);
    // Lost once more.
    for (var tries = 0; tries < 2; tries++) {
      await tester.tap(find.byKey(const Key('starting_chat_retry')));
      await step(tester);
      await tester.pump(const Duration(seconds: 31));
      await step(tester);
    }
    expect(client.calls.where((c) => c.startsWith('create')), hasLength(2));
    client.addRoom(second, creator: client.me).summary = withSofia();
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {first, second});
    client.state(second, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    for (var i = 0; i < 8; i++) {
      client.synced();
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(selectedRoomIdProvider), second);
    expect(container.read(heldBackRoomsProvider), {first});
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets("holds back a lost room taken for another person's", (
    tester,
  ) async {
    const lost = '!lost:example.org';
    client
      ..withKeys.addAll([_sofia, '@tom:example.org'])
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client
      ..refuse.remove('create')
      ..createGate = Completer<void>();
    unawaited(
      container.read(startingChatsProvider.notifier).start('@tom:example.org'),
    );
    await step(tester);
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    final starting = container.read(startingChatsProvider);
    expect(
      {for (final chat in starting) chat.userId: chat.early},
      {'@tom:example.org': lost, _sofia: null},
    );
    client.createGate!.complete();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), contains(lost));
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), contains(lost));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
  });

  testWidgets(
    'does not hold back for good what is only taken for a lost room',
    (tester) async {
      client
        ..withKeys.add(_sofia)
        ..refuse['create'] = Exception('504')
        ..refuse['read'] = MatrixException.fromJson({'errcode': 'M_NOT_FOUND'});
      await pump(tester);
      unawaited(message(tester));
      await step(tester);
      for (final id in ['!one:example.org', '!two:example.org']) {
        client.addRoom(id, creator: client.me).summary = RoomSummary.fromJson({
          'm.joined_member_count': 1,
        });
      }
      for (var i = 0; i < 3; i++) {
        client.synced();
        await step(tester);
      }
      expect(container.read(heldBackRoomsProvider), hasLength(2));
      container.read(startingChatsProvider.notifier).clock = () =>
          DateTime.now().add(const Duration(minutes: 3));
      client.synced();
      await step(tester);
      expect(container.read(heldBackRoomsProvider), isEmpty);
      expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    },
  );

  testWidgets('still knows a group when the rooms were gone for a moment', (
    tester,
  ) async {
    const group = '!group:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(group);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.refuse['read'] = FakeMatrixClient.forbidden();
    joined(group, people: 5);
    client.synced();
    await step(tester);
    // Ignoring somebody clears them, and the SDK adds a sync of its own.
    final rooms = [...client.rooms];
    client.rooms.clear();
    client.onSync.add(SyncUpdate(nextBatch: ''));
    await step(tester);
    client.rooms.addAll(rooms);
    client.synced();
    await step(tester);
    expect(container.read(startingChatsProvider), isEmpty);
    expect(container.read(heldBackRoomsProvider), {group});
    expect(client.directChats[_sofia], isNull);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('holds back a lost room when the rooms were gone for a moment', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    final rooms = [...client.rooms];
    client.rooms.clear();
    client.onSync.add(SyncUpdate(nextBatch: ''));
    await step(tester);
    client.rooms.addAll(rooms);
    expect(container.read(heldBackRoomsProvider), {lost});
  });

  testWidgets('encrypts a lost room beside another one filed as the chat', (
    tester,
  ) async {
    const first = '!first:example.org';
    const second = '!second:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    for (final id in [first, second]) {
      client.addRoom(id, creator: client.me).summary = withSofia();
    }
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [second],
      },
    );
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {first, second});
    client.refuse['read'] = MatrixException.fromJson({
      'errcode': 'M_NOT_FOUND',
    });
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    unawaited(message(tester));
    for (var i = 0; i < 8; i++) {
      client.synced();
      await tester.pump(const Duration(seconds: 5));
    }
    final open = container.read(selectedRoomIdProvider)!;
    expect(client.getRoomById(open)?.encrypted, isTrue);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('holds a lost room back whoever of several it was for', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    const theirs = '!theirs:example.org';
    const others = ['@tom:example.org', '@mia:example.org'];
    client
      ..withKeys.addAll([_sofia, ...others])
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    for (final id in others) {
      unawaited(container.read(startingChatsProvider.notifier).start(id));
    }
    await step(tester);
    final room = client.addRoom(lost, creator: client.me)
      ..summary = RoomSummary.fromJson({'m.joined_member_count': 1});
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {lost});
    client.addRoom(theirs, members: [_sofia]);
    client.state(theirs, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    client.synced();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    room.summary = withSofia();
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {lost});
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a guess answered first does not open the room unencrypted', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    client
      ..withKeys.add(_sofia)
      ..holdState = true
      ..staleRead = true
      ..refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final room = client.addRoom(lost, creator: client.me)
      ..summary = RoomSummary.fromJson({'m.joined_member_count': 1});
    client.synced();
    await step(tester);
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    // The guess is due with the sync that starts the chat.
    room.summary = withSofia();
    client.synced();
    await step(tester);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(client.calls.where((c) => c.startsWith('state $lost')), isNotEmpty);
    expect(container.read(plainChatsProvider), isEmpty);
    expect(container.read(heldBackRoomsProvider), contains(lost));
    expect(container.read(selectedRoomIdProvider), _id);
  });

  testWidgets('an older answer does not undo that the room was encrypted', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    client
      ..withKeys.add(_sofia)
      ..holdState = true
      ..staleRead = true
      ..refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final room = client.addRoom(lost, creator: client.me)
      ..summary = RoomSummary.fromJson({'m.joined_member_count': 1});
    client.synced();
    await step(tester);
    final older = client.readGate = Completer<void>();
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    client.synced();
    await step(tester);
    // Asked, but not answered yet.
    client.readGate = null;
    room.summary = withSofia();
    client.synced();
    await step(tester);
    expect(client.calls.where((c) => c.startsWith('state $lost')), isNotEmpty);
    older.complete();
    await step(tester);
    // Though the sync has not said so yet.
    expect(room.encrypted, isFalse);
    expect(container.read(plainChatsProvider), isEmpty);
    expect(container.read(heldBackRoomsProvider), contains(lost));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(container.read(heldBackRoomsProvider), contains(lost));
  });

  testWidgets("a closed chat does not come back for another person's room", (
    tester,
  ) async {
    const room = '!room:example.org';
    client
      ..withKeys.addAll([_sofia, '@tom:example.org'])
      ..refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client
      ..refuse.remove('create')
      ..createGate = Completer<void>();
    unawaited(
      container.read(startingChatsProvider.notifier).start('@tom:example.org'),
    );
    await step(tester);
    client.addRoom(room, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
      expect(container.read(startingChatsProvider).map((chat) => chat.userId), [
        '@tom:example.org',
      ]);
      expect(container.read(heldBackRoomsProvider), {room});
    }
    client.createGate!.complete();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
  });

  testWidgets('does not lock a room again that is known not to be encrypted', (
    tester,
  ) async {
    const mine = '!mine:example.org';
    const theirs = '!theirs:example.org';
    client
      ..withKeys.addAll([_sofia, '@tom:example.org'])
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = MatrixException.fromJson({'errcode': 'M_NOT_FOUND'});
    await pump(tester);
    unawaited(message(tester));
    unawaited(
      container.read(startingChatsProvider.notifier).start('@tom:example.org'),
    );
    await step(tester);
    client.addRoom(mine, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {mine});
    // Hers goes on in another, and leaves that one to be asked about.
    client.addRoom(theirs, members: [_sofia]);
    client.state(theirs, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    client.synced();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 3));
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
    }
    expect(container.read(startingChatsProvider), hasLength(1));
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(container.read(startingRoomsProvider), isEmpty);
    await tester.pump(const Duration(seconds: 31));
  });

  for (final late in [false, true]) {
    testWidgets('holds back all lost rooms of a closed chat'
        '${late ? ', which come later' : ''}', (tester) async {
      const first = '!first:example.org';
      const second = '!second:example.org';
      void arrive() {
        client.addRoom(first, creator: client.me).summary = late
            ? withSofia()
            : RoomSummary.fromJson({'m.joined_member_count': 1});
        if (late) {
          client.state(first, EventTypes.Encryption, {
            'algorithm': 'm.megolm.v1.aes-sha2',
          });
        }
        client.addRoom(second, creator: client.me).summary =
            RoomSummary.fromJson({'m.joined_member_count': 1});
        client.synced();
      }

      client
        ..withKeys.add(_sofia)
        ..refuse['create'] = Exception('504')
        ..refuse['read'] = FakeMatrixClient.forbidden();
      await pump(tester);
      unawaited(message(tester));
      await step(tester);
      client.joinedOnServer = ['!owed:example.org'];
      for (var tries = 0; tries < 2; tries++) {
        await tester.tap(find.byKey(const Key('starting_chat_retry')));
        await step(tester);
        await tester.pump(const Duration(seconds: 31));
        await step(tester);
      }
      expect(client.calls.where((c) => c.startsWith('create')), hasLength(2));
      if (!late) arrive();
      await step(tester);
      await tester.tap(find.byKey(const Key('starting_chat_close')));
      await step(tester);
      if (late) arrive();
      for (var i = 0; i < 3; i++) {
        client.synced();
        await step(tester);
        expect(
          container.read(heldBackRoomsProvider),
          late ? {second} : {first, second},
        );
      }
      await tester.pump(const Duration(seconds: 6));
    });
  }

  testWidgets('holds back a lost room that comes while the chat is about '
      'another', (tester) async {
    const lost = '!lost:example.org';
    const theirs = '!theirs:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'})
      ..refuse['create'] = Exception('504')
      ..refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    invited(theirs);
    for (var i = 0; i < 3; i++) {
      await message(tester);
      await step(tester);
    }
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    joined(theirs);
    client.synced();
    await step(tester);
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {lost, theirs});
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
  });

  testWidgets("does not lock a room that turned out to be somebody else's", (
    tester,
  ) async {
    const lenas = '!lenas:example.org';
    client.refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final room = client.addRoom(lenas, creator: client.me)
      ..summary = RoomSummary.fromJson({'m.joined_member_count': 1});
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {lenas});
    client
      ..joinedOnServer = [lenas]
      ..refuse.remove('create')
      ..createGate = Completer<void>()
      ..refuse['read'] = FakeMatrixClient.forbidden();
    for (var tries = 0; tries < 2; tries++) {
      await tester.tap(find.byKey(const Key('starting_chat_retry')));
      await step(tester);
      if (tries == 0) await tester.pump(const Duration(seconds: 31));
      await step(tester);
    }
    room.summary = RoomSummary.fromJson({
      'm.joined_member_count': 1,
      'm.invited_member_count': 1,
      'm.heroes': [_lena],
    });
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    client.createGate!.complete();
    for (var i = 0; i < 3; i++) {
      await step(tester);
      client.synced();
    }
    expect(container.read(heldBackRoomsProvider), isNot(contains(lenas)));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
  });

  testWidgets('files no group as their chat before a sync tells of it', (
    tester,
  ) async {
    const group = '!group:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(group);
    await message(tester);
    await step(tester);
    // The sync has brought it, but is not through with the other rooms.
    joined(group, people: 5);
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    client.synced();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(client.directChats[_sofia], [_made]);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('holds a group back that is counted as it is joined', (
    tester,
  ) async {
    const group = '!group:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(group);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.refuse['read'] = FakeMatrixClient.forbidden();
    joined(group, people: 5);
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {group});
    expect(container.read(startingChatsProvider), isEmpty);
    client.state(group, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a bridge bot in the room does not close its chat', (
    tester,
  ) async {
    client.refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    client.getRoomById(_made)!.summary = RoomSummary.fromJson({
      'm.joined_member_count': 3,
    });
    client.synced();
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
  });

  testWidgets('goes on in their invite when the room made was left', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    client.refuse['read'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    client.refuse.remove('read');
    client.getRoomById(_made)!.membership = Membership.leave;
    invited(theirs);
    await step(tester);
    client.joinGate = Completer<void>();
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    joined(theirs);
    client.synced();
    await step(tester);
    client.joinGate!.complete();
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), theirs);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('does not encrypt a room in use on a guess', (tester) async {
    const theirs = '!theirs:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = Exception('504');
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.addRoom(theirs, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [theirs],
      },
    );
    final room = client.addRoom(_made, creator: client.me, members: [_sofia])
      ..summary = withSofia();
    room.lastEvent = Event(
      type: EventTypes.Message,
      content: {'msgtype': 'm.text', 'body': 'Hey'},
      eventId: r'$1',
      senderId: client.me,
      originServerTs: DateTime(2100),
      room: room,
    );
    for (var i = 0; i < 3; i++) {
      client.synced();
      await step(tester);
    }
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(client.calls.where((c) => c.startsWith('state ')), isEmpty);
    expect(room.encrypted, isFalse);
  });

  testWidgets('asks again about a room that was left and joined again', (
    tester,
  ) async {
    await pump(tester);
    expect(await message(tester), _made);
    await step(tester);
    client.getRoomById(_made)!.membership = Membership.leave;
    client.synced();
    await step(tester);
    client.readGate = Completer<void>();
    invited(_made);
    await step(tester);
    client.getRoomById(_made)!.membership = Membership.invite;
    unawaited(message(tester));
    await step(tester);
    client.getRoomById(_made)!.membership = Membership.join;
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {_made});
    client.readGate!.complete();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
  });

  testWidgets('goes on in the room just made, filed or not', (tester) async {
    client.refuse['account-data'] = FakeMatrixClient.forbidden();
    await pump(tester);
    expect(await message(tester), _made);
    await step(tester);
    client.addRoom('!other:example.org', members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: ['!other:example.org'],
      },
    );
    client.synced();
    await step(tester);
    expect(await message(tester), _made);
  });

  testWidgets('asks about an unencrypted room that comes after Close', (
    tester,
  ) async {
    client
      ..arrivalGate = Completer<void>()
      ..readGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.arrivalGate!.complete();
    await step(tester);
    expect(container.read(startingRoomsProvider), contains(_made));
    client.readGate!.complete();
    await step(tester);
    expect(container.read(startingRoomsProvider), isEmpty);
    expect(container.read(startingChatsProvider), isEmpty);
    // Not opened, as it was closed.
    expect(container.read(selectedRoomIdProvider), isNull);
  });

  for (final phone in [false, true]) {
    testWidgets('says when it is not encrypted${phone ? ', on a phone' : ''}', (
      tester,
    ) async {
      await pump(tester, phone: phone);
      final note = find.byKey(const Key('plain_chat_note'));
      unawaited(message(tester));
      await step(tester);
      expect(
        find.descendant(
          of: note,
          matching: find.text(
            'Sofia has no device that can read encrypted messages.',
          ),
        ),
        findsOneWidget,
      );
      final field = find.byKey(const Key('composer_field'));
      await tester.showKeyboard(field);
      await tester.tap(
        find.byKey(const Key('plain_chat_note_ok')),
        kind: phone ? PointerDeviceKind.touch : PointerDeviceKind.mouse,
      );
      await step(tester);
      expect(note, findsNothing);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      // The open padlock stays, for as long as it is true.
      expect(find.byIcon(Icons.lock_open), findsOneWidget);
      client.state(_made, EventTypes.Encryption, {
        'algorithm': 'm.megolm.v1.aes-sha2',
      });
      client.synced();
      await step(tester);
      expect(find.byIcon(Icons.lock_open), findsNothing);
    });
  }

  testWidgets('names the person, whatever the room is called', (tester) async {
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.state(_made, EventTypes.RoomName, {'name': 'Weekend'});
    client.synced();
    await step(tester);
    expect(
      find.text('Sofia has no device that can read encrypted messages.'),
      findsOneWidget,
    );
  });

  testWidgets('leaves the composer room where there is little', (tester) async {
    final container = ProviderContainer(
      overrides: [clientProvider.overrideWithValue(client)],
    );
    addTearDown(container.dispose);
    container.read(plainChatsProvider.notifier).add((
      account: client.userID,
      roomId: _lenaRoom,
    ), PlainChatReason.homeserver);
    for (final (height, composer) in [
      (90.0, 54.0),
      (160.0, 150.0),
      (54.0, 54.0),
      (400.0, 54.0),
    ]) {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height),
                  child: PlainChatNote(
                    roomId: _lenaRoom,
                    composer: SizedBox(
                      key: const Key('composer'),
                      height: composer,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await step(tester);
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byKey(const Key('composer'))).height,
        composer,
      );
      expect(find.byKey(const Key('plain_chat_note')), findsOneWidget);
    }
  });

  testWidgets('says so in an encrypted room this app cannot encrypt for', (
    tester,
  ) async {
    client.canEncrypt = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    client.state(_made, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.synced();
    await step(tester);
    expect(find.byKey(const Key('encryption_down_card')), findsOneWidget);
    expect(find.byKey(const Key('plain_chat_note')), findsNothing);
    expect(
      find.descendant(
        of: find.byType(EncryptionMark),
        matching: find.byIcon(Icons.no_encryption),
      ),
      findsOneWidget,
    );
  });

  testWidgets('sends without the note being put away', (tester) async {
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.enterText(find.byKey(const Key('composer_field')), 'Hey');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await step(tester);
    expect(container.read(messageDraftsProvider), isEmpty);
    expect(find.byKey(const Key('plain_chat_note')), findsOneWidget);
  });

  testWidgets('the note goes when the chat is encrypted after all', (
    tester,
  ) async {
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    expect(container.read(plainChatsProvider), hasLength(1));
    client.state(_made, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.synced();
    await step(tester);
    // She has a device by now, which is only known a little later.
    client.withKeys.add(_sofia);
    await client.updateUserDeviceKeys(additionalUsers: {_sofia});
    client.synced();
    await step(tester);
    expect(find.byKey(const Key('plain_chat_note')), findsNothing);
  });

  testWidgets('the note is only for the account that made the chat', (
    tester,
  ) async {
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final note = find.byKey(const Key('plain_chat_note'));
    final notes = container.read(plainChatsProvider.notifier);
    final mine = (account: client.userID, roomId: _made);
    expect(note, findsOneWidget);
    notes.dismiss(mine);
    notes.add((account: _lena, roomId: _made), PlainChatReason.person);
    await step(tester);
    expect(note, findsNothing);
    notes.add(mine, PlainChatReason.person);
    await step(tester);
    expect(note, findsOneWidget);
  });

  testWidgets('a refusal is said in the chat, and can be tried again', (
    tester,
  ) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    expect(await message(tester), isNull);
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    await tester.enterText(find.byKey(_field), 'Hey');

    client.refuse.clear();
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(container.read(messageDraftsProvider), {_made: 'Hey'});
  });

  testWidgets('trying again does not make a second room', (tester) async {
    final gate = client.arrivalGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    expect(client.created, hasLength(1));
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    gate.complete();
    await step(tester);
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('a room that comes late after all is opened', (tester) async {
    final gate = client.arrivalGate = Completer<void>();
    await pump(tester);
    final done = message(tester);
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Hey');
    await tester.pump(const Duration(seconds: 31));
    expect(await done, isNull);
    await step(tester);
    expect(find.text('The homeserver did not answer.'), findsOneWidget);
    gate.complete();
    await step(tester);
    expect(find.byKey(_tile), findsNothing);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(container.read(messageDraftsProvider), {_made: 'Hey'});
  });

  testWidgets('also when it could not be filed either', (tester) async {
    final gate = client.arrivalGate = Completer<void>();
    client.refuse['account-data'] = FakeMatrixClient.forbidden();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    gate.complete();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('goes on with a room the homeserver answers late with', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    final done = message(tester);
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    expect(await done, isNull);
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    gate.complete();
    await step(tester);
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('is not made unencrypted because a server is away', (
    tester,
  ) async {
    client.unreachable.add('example.org');
    await pump(tester);
    expect(await message(tester), isNull);
    await step(tester);
    expect(client.created, isEmpty);
    expect(find.text('Their homeserver did not answer.'), findsOneWidget);
  });

  testWidgets('a room already open in the other pane is not shown twice', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Hey');
    container.read(splitViewProvider.notifier).openBeside(_id);
    container
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _made);
    await step(tester);
    await tester.enterText(find.byKey(const Key('composer_field')), 'Hi');
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    expect(container.read(splitViewProvider).isOpen, isFalse);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('composer_field')))
          .controller!
          .text,
      'Hi\nHey',
    );
  });

  testWidgets('waits for the devices of the person, then opens', (
    tester,
  ) async {
    client.withKeys.add(_sofia);
    final gate = client.keysGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    expect(client.created, hasLength(1));
    expect(find.byKey(_view), findsOneWidget);
    gate.complete();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('trying again while the homeserver is still at it waits', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    gate.complete();
    await step(tester);
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('a room made for a chat that was closed is used again', (
    tester,
  ) async {
    final gate = client.arrivalGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    unawaited(message(tester));
    await step(tester);
    gate.complete();
    await step(tester);
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('opens without being filed, which is tried again', (
    tester,
  ) async {
    client.refuse['account-data'] = FakeMatrixClient.forbidden();
    await pump(tester);
    expect(await message(tester), _made);
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    client.refuse.clear();
    client.synced();
    await step(tester);
    expect(client.directChats.containsKey(_sofia), isFalse);
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 1));
    client.synced();
    await step(tester);
    expect(client.directChats[_sofia], [_made]);
  });

  testWidgets('nothing leads into the room before the devices are known', (
    tester,
  ) async {
    client.withKeys.add(_sofia);
    final gate = client.keysGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    expect(client.directChats[_sofia], [_made]);
    expect(find.byKey(_tile), findsOneWidget);
    expect(
      container.read(floatingRoomListProvider(kHomeSpaceId)).items.map((r) {
        return r.id;
      }),
      [_lenaRoom],
    );
    unawaited(message(tester));
    await step(tester);
    openRoomIn(container, _made);
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _id);
    container.read(splitViewProvider.notifier)
      ..openBeside(_made)
      ..openFromList(spaceId: kHomeSpaceId, roomId: _lenaRoom);
    await step(tester);
    expect(container.read(splitViewProvider).roomId, _id);
    container.read(splitViewProvider.notifier).moveToFirst();
    container.read(chatWindowsProvider.notifier).open(_made, roomName: 'Sofia');
    await step(tester);
    expect(container.read(chatWindowsProvider), isEmpty);
    expect(container.read(selectedRoomIdProvider), _id);
    gate.complete();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('its own room goes before an invite that cannot be joined', (
    tester,
  ) async {
    final gate = client.arrivalGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    client.refuse['join'] = FakeMatrixClient.forbidden();
    invited('!theirs:example.org');
    gate.complete();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('asks again for devices the SDK could not get', (tester) async {
    client
      ..withKeys.add(_sofia)
      ..keysFail = 1;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    expect(find.byKey(_view), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(client.calls.where((call) => call == 'devices $_sofia'), [
      'devices $_sofia',
      'devices $_sofia',
    ]);
  });

  testWidgets('two at once are both filed, however slow the sync', (
    tester,
  ) async {
    const max = '@max:example.org';
    client.directChatsSync = false;
    await pump(tester);
    final starting = container.read(startingChatsProvider.notifier);
    unawaited(starting.start(_sofia));
    await step(tester);
    unawaited(starting.start(max));
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 6));
    expect(client.directChatsWritten, {
      _lena: [_lenaRoom],
      _sofia: [_made],
      max: ['!created2:example.org'],
    });
    expect(container.read(startingChatsProvider), isEmpty);
  });

  testWidgets('asking again before the sync files it opens the same room', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(await message(tester), _made);
    expect(client.created, hasLength(1));
  });

  testWidgets('a room that comes after closing is filed all the same', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    gate.complete();
    await step(tester);
    expect(client.directChats[_sofia], [_made]);
    expect(find.byKey(_tile), findsNothing);
    expect(container.read(selectedRoomIdProvider), isNull);
  });

  testWidgets('an invite that cannot be joined does not stand in the way', (
    tester,
  ) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    invited('!theirs:example.org');
    client.refuse
      ..clear()
      ..['join'] = http.ClientException('offline');
    final retry = find.byKey(const Key('starting_chat_retry'));
    await tester.tap(retry);
    await step(tester);
    expect(client.created, isEmpty);
    // A proxy's page while the homeserver restarts says nothing of the invite.
    client.refuse['join'] = Exception('http error response');
    for (var tries = 0; tries < 3; tries++) {
      await tester.tap(retry);
      await step(tester);
      expect(client.created, isEmpty);
    }
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    for (var tries = 0; tries < 2; tries++) {
      await tester.tap(retry);
      await step(tester);
      expect(client.created, isEmpty);
    }
    await tester.tap(retry);
    await step(tester);
    expect(client.calls, isNot(contains('leave !theirs:example.org')));
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('an invite joined after all is where the chat goes on', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    invited(theirs);
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    joined(theirs);
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), theirs);
    expect(client.directChats[_sofia], [theirs]);
  });

  testWidgets('the chat made goes before an invite that is still there', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    invited('!theirs:example.org');
    expect(await message(tester), _made);
    expect(client.calls, isNot(contains(startsWith('join !theirs'))));
  });

  testWidgets('messaging somebody who has asked for a chat joins it', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    await pump(tester);
    invited(theirs);
    unawaited(message(tester));
    await step(tester);
    expect(client.created, isEmpty);
    expect(container.read(selectedRoomIdProvider), theirs);
  });

  testWidgets('trying again joins the chat the person has asked for', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    invited(theirs);
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _id);
    client.refuse.clear();
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    expect(find.byKey(_tile), findsNothing);
    expect(client.created, isEmpty);
    expect(client.getRoomById(theirs)!.membership, Membership.join);
    expect(container.read(selectedRoomIdProvider), theirs);
    expect(client.directChats[_sofia], [theirs]);
  });

  testWidgets('has the focus again after a look at another app', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await step(tester);
    gate.complete();
    await step(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await step(tester);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('composer_field')))
          .focusNode!
          .hasFocus,
      isTrue,
    );
  });

  testWidgets('says when it is there after a failure', (tester) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    final starting = container.read(startingChatsProvider.notifier);
    final made = starting.made(_sofia);
    client.refuse.clear();
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    expect(await made, _made);
    expect(await starting.made(_sofia), isNull);
  });

  testWidgets('nothing of it is left for whoever signs in next', (
    tester,
  ) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Hey');
    client.onLoginStateChanged.add(LoginState.softLoggedOut);
    await step(tester);
    expect(find.byKey(_tile), findsOneWidget);
    client.loggedOut = true;
    client.onLoginStateChanged.add(LoginState.loggedOut);
    await tester.pump();
    expect(container.read(startingChatsProvider), isEmpty);
    await tester.pump();
    expect(container.read(messageDraftsProvider), isEmpty);
    expect(container.read(selectedRoomIdProvider), isNull);
    client.loggedOut = false;
  });

  testWidgets('goes no further in the name of whoever signs in next', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    final done = message(tester);
    await step(tester);
    client.loggedOut = true;
    client.onLoginStateChanged.add(LoginState.loggedOut);
    await step(tester);
    client
      ..loggedOut = false
      ..me = '@next:example.org';
    client.onLoginStateChanged.add(LoginState.loggedIn);
    await step(tester);
    gate.complete();
    await step(tester);
    expect(await done, isNull);
    expect(client.directChats.containsKey(_sofia), isFalse);
  });

  testWidgets('writing to them while it is being made drops the call', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    final stillAsked = container
        .read(startingChatsProvider.notifier)
        .askForCall(_sofia);
    await step(tester);
    expect(stillAsked(), isTrue);
    unawaited(message(tester));
    expect(stillAsked(), isFalse);
    gate.complete();
    await step(tester);
  });

  testWidgets('writing to them later is not taken for the call', (
    tester,
  ) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    final made = container.read(startingChatsProvider.notifier).made(_sofia);
    client.refuse.clear();
    unawaited(message(tester));
    await step(tester);
    expect(await made, isNull);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('goes below what is in the room without drafts being kept', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    container
        .read(chatPrefsProvider.notifier)
        .update((prefs) => prefs.copyWith(keepDrafts: false));
    unawaited(message(tester));
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Hey');
    container.read(splitViewProvider.notifier).openBeside(_id);
    container
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _made);
    await step(tester);
    final field = find.byKey(const Key('composer_field'));
    await tester.enterText(field, 'Hi');
    final text = tester.widget<TextField>(field).controller!;
    text.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    expect(text.text, 'Hi\nHey');
    // Nobody was typing in the chat that is gone.
    expect(text.selection, const TextSelection(baseOffset: 0, extentOffset: 2));
  });

  testWidgets('the focus goes to the other pane that has the room', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    container.read(splitViewProvider.notifier).openBeside(_id);
    container
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _made);
    await step(tester);
    final field = find.byKey(const Key('composer_field'));
    await tester.enterText(field, 'Hi');
    await tester.tap(find.byKey(_field));
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    final composer = tester.widget<TextField>(field);
    expect(composer.controller!.text, 'Hi');
    expect(composer.focusNode!.hasFocus, isTrue);
  });

  testWidgets('nothing is sent from a pane that has the room too early', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    container
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _made);
    await step(tester);
    final field = find.byKey(const Key('composer_field'));
    await tester.enterText(field, 'Hi');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await step(tester);
    expect(tester.widget<TextField>(field).controller!.text, 'Hi');
    expect(find.byTooltip('Starting the chat…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    expect(find.byTooltip('Starting the chat…'), findsNothing);
  });

  testWidgets('typing goes on in the other pane that has the room', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    container.read(splitViewProvider.notifier).openBeside(_id);
    container
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _made);
    await step(tester);
    final field = find.byKey(const Key('composer_field'));
    await tester.enterText(field, 'Hi');
    await tester.enterText(find.byKey(_field), 'Hey');
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    final composer = tester.widget<TextField>(field);
    expect(composer.controller!.text, 'Hi\nHey');
    expect(
      composer.controller!.selection,
      const TextSelection.collapsed(offset: 6),
    );
    expect(composer.focusNode!.hasFocus, isTrue);
  });

  testWidgets('typing does not go on in a message being edited', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    container.read(splitViewProvider.notifier).openBeside(_id);
    container
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: kHomeSpaceId, roomId: _made);
    await step(tester);
    container
        .read(composerTargetsProvider.notifier)
        .edit(
          Event(
            type: EventTypes.Message,
            content: {'msgtype': 'm.text', 'body': 'Old'},
            eventId: r'$old',
            senderId: client.me,
            originServerTs: DateTime(2026),
            room: client.getRoomById(_made)!,
          ),
          text: 'Old',
        );
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Hey');
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    final composer = tester.widget<TextField>(
      find.byKey(const Key('composer_field')),
    );
    expect(composer.controller!.text, 'Old');
    expect(composer.focusNode!.hasFocus, isFalse);
    expect(container.read(messageDraftsProvider), {_made: 'Hey'});
  });

  testWidgets('typing does not go on in an edit left open in the room', (
    tester,
  ) async {
    client.directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    container
        .read(composerTargetsProvider.notifier)
        .edit(
          Event(
            type: EventTypes.Message,
            content: {'msgtype': 'm.text', 'body': 'Old'},
            eventId: r'$old',
            senderId: client.me,
            originServerTs: DateTime(2026),
            room: client.getRoomById(_made)!,
          ),
          text: 'Old',
        );
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Hey');
    await tester.pump(const Duration(seconds: 6));
    await step(tester);
    final composer = tester.widget<TextField>(
      find.byKey(const Key('composer_field')),
    );
    expect(composer.controller!.text, 'Old');
    expect(composer.focusNode!.hasFocus, isFalse);
    expect(container.read(messageDraftsProvider), {_made: 'Hey'});
  });

  testWidgets('keeps the direct chats this device has not heard of', (
    tester,
  ) async {
    client.accountData.remove('m.direct');
    client.directChatsWritten = {
      _lena: [_lenaRoom],
    };
    await pump(tester);
    await message(tester);
    await step(tester);
    expect(client.directChats, {
      _lena: [_lenaRoom],
      _sofia: [_made],
    });
  });

  testWidgets('goes on with a room whose answer was lost', (tester) async {
    client
      ..loseCreated = true
      ..arrivalGate = Completer<void>();
    await pump(tester);
    expect(await message(tester), isNull);
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    client.arrivalGate!.complete();
    await step(tester);
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), _made);
    expect(client.directChats[_sofia], [_made]);
  });

  testWidgets('waits for a lost room the homeserver knows of', (tester) async {
    client
      ..loseCreated = true
      ..arrivalGate = Completer<void>();
    await pump(tester);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    expect(client.created, hasLength(1));
    client.arrivalGate!.complete();
    await step(tester);
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('finds a lost room the homeserver was still making', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    client.refuse['create'] = Exception('connection closed');
    await pump(tester);
    await message(tester);
    await step(tester);
    client.refuse.clear();
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await tester.pump(const Duration(seconds: 1));
    client.joinedOnServer = [lost];
    await tester.pump(const Duration(seconds: 2));
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.heroes': [_sofia],
      'm.joined_member_count': 1,
      'm.invited_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(client.created, isEmpty);
    expect(container.read(selectedRoomIdProvider), lost);
  });

  testWidgets('still knows a lost room after a refusal', (tester) async {
    const lost = '!lost:example.org';
    client.refuse['create'] = Exception('504');
    await pump(tester);
    await message(tester);
    await step(tester);
    client.refuse['create'] = MatrixException.fromJson({
      'errcode': 'M_LIMIT_EXCEEDED',
    });
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.heroes': [_sofia],
      'm.joined_member_count': 1,
      'm.invited_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), lost);
  });

  testWidgets('files a lost room that comes after its chat was closed', (
    tester,
  ) async {
    client
      ..loseCreated = true
      ..arrivalGate = Completer<void>();
    await pump(tester);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.arrivalGate!.complete();
    await step(tester);
    expect(client.directChats[_sofia], [_made]);
  });

  testWidgets('finds a room made although the homeserver had an error', (
    tester,
  ) async {
    const lost = '!lost:example.org';
    client.refuse['create'] = MatrixException.fromJson({
      'errcode': 'M_UNKNOWN',
    });
    await pump(tester);
    await message(tester);
    await step(tester);
    client.addRoom(lost, creator: client.me).summary = RoomSummary.fromJson({
      'm.heroes': [_sofia],
      'm.joined_member_count': 1,
      'm.invited_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), lost);
  });

  testWidgets('Close takes back the call, also when the row stays', (
    tester,
  ) async {
    client
      ..withKeys.add(_sofia)
      ..encryptionGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final starting = container.read(startingChatsProvider.notifier);
    final stillAsked = starting.askForCall(_sofia);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    expect(container.read(startingChatsProvider), hasLength(1));
    expect(stillAsked(), isFalse);
  });

  testWidgets('does not take a much later room for the one that was lost', (
    tester,
  ) async {
    client
      ..loseCreated = true
      ..arrivalGate = Completer<void>();
    await pump(tester);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    container.read(startingChatsProvider.notifier).clock = () =>
        DateTime.now().add(const Duration(minutes: 6));
    client.arrivalGate!.complete();
    await step(tester);
    expect(client.directChats[_sofia], isNull);
  });

  testWidgets('waits for the invite of a room that was lost', (tester) async {
    const lost = '!lost:example.org';
    client.refuse['create'] = Exception('504');
    await pump(tester);
    await message(tester);
    await step(tester);
    client
      ..refuse.clear()
      ..joinedOnServer = [lost];
    final room = client.addRoom(lost, creator: client.me)
      ..summary = RoomSummary.fromJson({'m.joined_member_count': 1});
    client.synced();
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    expect(client.created, isEmpty);
    room.summary = RoomSummary.fromJson({
      'm.heroes': [_sofia],
      'm.joined_member_count': 1,
      'm.invited_member_count': 1,
    });
    client.synced();
    await step(tester);
    expect(client.created, isEmpty);
    expect(container.read(selectedRoomIdProvider), lost);
  });

  testWidgets('does not wait forever for a room the sync never brings', (
    tester,
  ) async {
    client.refuse['create'] = Exception('504');
    await pump(tester);
    await message(tester);
    await step(tester);
    client
      ..refuse.clear()
      ..joinedOnServer = ['!stuck:example.org'];
    final retry = find.byKey(const Key('starting_chat_retry'));
    await tester.tap(retry);
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    expect(client.created, isEmpty);
    await tester.tap(retry);
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
  });

  testWidgets('does not take the invite to a group for the chat', (
    tester,
  ) async {
    const group = '!group:example.org';
    await pump(tester);
    invited(group);
    client.getRoomById(group)!.summary = RoomSummary.fromJson({
      'm.joined_member_count': 3,
    });
    await message(tester);
    await step(tester);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(client.directChats[_sofia], [_made]);
  });

  testWidgets('encrypts no room made elsewhere after a refusal', (
    tester,
  ) async {
    const elsewhere = '!elsewhere:example.org';
    client
      ..withKeys.add(_sofia)
      ..refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    client.addRoom(elsewhere, creator: client.me, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [elsewhere],
      },
    );
    client.synced();
    await step(tester);
    expect(container.read(selectedRoomIdProvider), elsewhere);
    expect(client.getRoomById(elsewhere)!.encrypted, isFalse);
  });

  testWidgets('holds back a doubtful room when another takes its place', (
    tester,
  ) async {
    const elsewhere = '!elsewhere:example.org';
    client
      ..withKeys.add(_sofia)
      ..encryptionGate = Completer<void>()
      ..directChatsSync = false;
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    client.addRoom(elsewhere, members: [_sofia]);
    client.state(elsewhere, EventTypes.Encryption, {
      'algorithm': 'm.megolm.v1.aes-sha2',
    });
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [elsewhere],
      },
    );
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), contains(_made));
    client.encryptionGate!.complete();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isNot(contains(_made)));
  });

  testWidgets('holds back an invite joined before the answer', (tester) async {
    const theirs = '!theirs:example.org';
    client.joinGate = Completer<void>();
    await pump(tester);
    invited(theirs);
    unawaited(message(tester));
    await step(tester);
    joined(theirs);
    client.synced();
    await step(tester);
    expect(container.read(startingRoomsProvider), contains(theirs));
    client.joinGate!.complete();
    await step(tester);
    expect(container.read(startingRoomsProvider), isEmpty);
    expect(container.read(selectedRoomIdProvider), theirs);
  });

  testWidgets('asks about an invite joined after its chat was closed', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    client.joinGate = Completer<void>();
    await pump(tester);
    invited(theirs);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    client.readGate = Completer<void>();
    joined(theirs);
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), {theirs});
    client.readGate!.complete();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(container.read(startingChatsProvider), isEmpty);
    client.joinGate!.complete();
    await step(tester);
  });

  for (final filed in [true, false]) {
    testWidgets('an invite joined late does not replace the chat in use'
        '${filed ? '' : ', filed or not'}', (tester) async {
      const theirs = '!theirs:example.org';
      client.refuse['join'] = MatrixException.fromJson({
        'errcode': 'M_UNKNOWN',
      });
      if (!filed) client.refuse['account-data'] = FakeMatrixClient.forbidden();
      await pump(tester);
      invited(theirs);
      for (var i = 0; i < 2; i++) {
        await message(tester);
        await step(tester);
      }
      expect(await message(tester), _made);
      await step(tester);
      expect(container.read(heldBackRoomsProvider), isEmpty);
      client.readGate = Completer<void>();
      joined(theirs);
      client.synced();
      await step(tester);
      client.synced();
      await step(tester);
      expect(container.read(startingChatsProvider), isEmpty);
      expect(container.read(heldBackRoomsProvider), {theirs});
      expect(await message(tester), _made);
      client.readGate!.complete();
      await step(tester);
      expect(container.read(heldBackRoomsProvider), isEmpty);
      expect(await message(tester), _made);
      await tester.pump(const Duration(seconds: 6));
    });
  }

  testWidgets('files an invite joined after its chat was closed', (
    tester,
  ) async {
    const theirs = '!theirs:example.org';
    client.refuse['join'] = MatrixException.fromJson({'errcode': 'M_UNKNOWN'});
    await pump(tester);
    invited(theirs);
    await message(tester);
    await step(tester);
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    joined(theirs);
    client.synced();
    await step(tester);
    expect(client.directChats[_sofia], [theirs]);
  });

  testWidgets('does not take a group for the room that was lost', (
    tester,
  ) async {
    client.loseCreated = true;
    client.arrivalGate = Completer<void>();
    await pump(tester);
    await message(tester);
    await step(tester);
    client
        .addRoom('!group:example.org', creator: client.me, members: [_sofia])
        .summary = RoomSummary.fromJson({
      'm.heroes': [_sofia],
      'm.joined_member_count': 1,
      'm.invited_member_count': 1,
    });
    client.state('!group:example.org', kGroupChatType, kGroupChatContent);
    client.synced();
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
  });

  testWidgets('makes a new room when the first one was left', (tester) async {
    client.arrivalGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.pump(const Duration(seconds: 31));
    await step(tester);
    client
      ..arrivalGate = null
      ..joinedOnServer = [];
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    expect(container.read(selectedRoomIdProvider), '!created2:example.org');
    expect(client.directChats[_sofia], contains('!created2:example.org'));
  });

  testWidgets('a second chat that fails is not taken for the first', (
    tester,
  ) async {
    await pump(tester);
    expect(await message(tester), _made);
    await step(tester);
    client.rooms.removeWhere((room) => room.id == _made);
    client.refuse['create'] = FakeMatrixClient.forbidden();
    expect(await message(tester), isNull);
    await step(tester);
    expect(find.byKey(const Key('starting_chat_failed')), findsOneWidget);
  });

  testWidgets('what was typed is kept without the drafts being kept', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Hey');
    container
        .read(chatPrefsProvider.notifier)
        .update((prefs) => prefs.copyWith(keepDrafts: false));
    container.read(messageDraftsProvider.notifier).clearAll();
    gate.complete();
    await step(tester);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('composer_field')))
          .controller!
          .text,
      'Hey',
    );
  });

  test('goes on with a room made while another account was open', () async {
    final account = NotifierProvider<_Account, Client>(() => _Account(client));
    final container = ProviderContainer(
      overrides: [
        clientProvider.overrideWith((ref) => ref.watch(account)),
        prefsProvider.overrideWithValue(await _emptyPrefs()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(startingChatsProvider, (_, _) {});
    final starting = container.read(startingChatsProvider.notifier);
    final gate = client.createGate = Completer<void>();
    unawaited(starting.start(_sofia));
    await pumpEventQueue();
    container.read(account.notifier).become(FakeMatrixClient(me: '@b:b.org'));
    container.read(startingChatsProvider);
    gate.complete();
    await pumpEventQueue();
    container.read(account.notifier).become(client);
    container.read(startingChatsProvider);
    await pumpEventQueue();
    client.synced();
    await pumpEventQueue();
    expect(client.created, hasLength(1));
    expect(client.directChats[_sofia], [_made]);
    expect(container.read(startingChatsProvider), isEmpty);
  });

  testWidgets('a late answer for another account does not lock an open chat', (
    tester,
  ) async {
    final account = NotifierProvider<_Account, Client>(() => _Account(client));
    final container = ProviderContainer(
      overrides: [
        clientProvider.overrideWith((ref) => ref.watch(account)),
        prefsProvider.overrideWithValue(await _emptyPrefs()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(startingChatsProvider, (_, _) {});
    final starting = container.read(startingChatsProvider.notifier);
    client.createGate = Completer<void>();
    unawaited(starting.start(_sofia));
    await step(tester);
    await tester.pump(const Duration(seconds: 61));
    // Found by the sync and asked about, all before the answer.
    client.addRoom(_made, creator: client.me, members: [_sofia]).summary =
        withSofia();
    client.synced();
    await step(tester);
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    container.read(account.notifier).become(FakeMatrixClient(me: '@b:b.org'));
    container.read(startingChatsProvider);
    client.createGate!.complete();
    await step(tester);
    container.read(account.notifier).become(client);
    container.read(startingChatsProvider);
    await step(tester);
    client.synced();
    await step(tester);
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(container.read(startingChatsProvider), isEmpty);
  });

  test('goes on in the chat in use after another account', () async {
    const other = '!other:example.org';
    final account = NotifierProvider<_Account, Client>(() => _Account(client));
    final container = ProviderContainer(
      overrides: [
        clientProvider.overrideWith((ref) => ref.watch(account)),
        prefsProvider.overrideWithValue(await _emptyPrefs()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(startingChatsProvider, (_, _) {});
    final starting = container.read(startingChatsProvider.notifier);
    client.refuse['create'] = Exception('504');
    await starting.start(_sofia);
    for (final chat in container.read(startingChatsProvider)) {
      starting.dismiss(chat);
    }
    client.addRoom(other, members: [_sofia]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _sofia: [other],
      },
    );
    client.readGate = Completer<void>();
    client.addRoom(_made, creator: client.me, members: [_sofia]).summary =
        withSofia();
    client.synced();
    await pumpEventQueue();
    expect(container.read(heldBackRoomsProvider), contains(_made));
    container.read(account.notifier).become(FakeMatrixClient(me: '@b:b.org'));
    container.read(startingChatsProvider);
    await pumpEventQueue();
    container.read(account.notifier).become(client);
    container.read(startingChatsProvider);
    await pumpEventQueue();
    client.synced();
    await pumpEventQueue();
    expect(container.read(startingChatsProvider), isEmpty);
    expect(container.read(heldBackRoomsProvider), {_made});
    client.readGate!.complete();
    await pumpEventQueue();
    expect(container.read(heldBackRoomsProvider), isEmpty);
    expect(starting.directChatWith(_sofia), other);
  });

  test('still knows why it is not encrypted after another account', () async {
    final account = NotifierProvider<_Account, Client>(() => _Account(client));
    final container = ProviderContainer(
      overrides: [
        clientProvider.overrideWith((ref) => ref.watch(account)),
        prefsProvider.overrideWithValue(await _emptyPrefs()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(startingChatsProvider, (_, _) {});
    client.arrivalGate = Completer<void>();
    unawaited(
      container
          .read(startingChatsProvider.notifier)
          .start(_sofia, name: 'Sofia'),
    );
    await pumpEventQueue();
    container.read(account.notifier).become(FakeMatrixClient(me: '@b:b.org'));
    container.read(startingChatsProvider);
    await pumpEventQueue();
    container.read(account.notifier).become(client);
    container.read(startingChatsProvider);
    await pumpEventQueue();
    client.arrivalGate!.complete();
    await pumpEventQueue();
    expect(container.read(startingChatsProvider), isEmpty);
    expect(container.read(plainChatsProvider).values, [
      (reason: PlainChatReason.person, person: (userId: _sofia, name: 'Sofia')),
    ]);
  });

  test('files a chat later that was not when the account changed', () async {
    final account = NotifierProvider<_Account, Client>(() => _Account(client));
    final container = ProviderContainer(
      overrides: [
        clientProvider.overrideWith((ref) => ref.watch(account)),
        prefsProvider.overrideWithValue(await _emptyPrefs()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(startingChatsProvider, (_, _) {});
    client.refuse['account-data'] = FakeMatrixClient.forbidden();
    final starting = container.read(startingChatsProvider.notifier);
    expect(await starting.start(_sofia), _made);
    container.read(account.notifier).become(FakeMatrixClient(me: '@b:b.org'));
    container.read(startingChatsProvider);
    await pumpEventQueue();
    client.refuse.clear();
    container.read(account.notifier).become(client);
    container.read(startingChatsProvider);
    expect(starting.justMade(_sofia), _made);
    client.synced();
    await pumpEventQueue();
    expect(client.directChats[_sofia], [_made]);
  });

  test(
    'waits for a room still being made in the account come back to',
    () async {
      final account = NotifierProvider<_Account, Client>(
        () => _Account(client),
      );
      final container = ProviderContainer(
        overrides: [
          clientProvider.overrideWith((ref) => ref.watch(account)),
          prefsProvider.overrideWithValue(await _emptyPrefs()),
        ],
      );
      addTearDown(container.dispose);
      container.listen(startingChatsProvider, (_, _) {});
      final starting = container.read(startingChatsProvider.notifier);
      final gate = client.createGate = Completer<void>();
      unawaited(starting.start(_sofia));
      await pumpEventQueue();
      container.read(account.notifier).become(FakeMatrixClient(me: '@b:b.org'));
      container.read(startingChatsProvider);
      await pumpEventQueue();
      container.read(account.notifier).become(client);
      expect(container.read(startingChatsProvider).single.failed, isTrue);
      await pumpEventQueue();
      gate.complete();
      await pumpEventQueue();
      client.synced();
      await pumpEventQueue();
      expect(client.created, hasLength(1));
      expect(client.directChats[_sofia], [_made]);
      expect(container.read(startingChatsProvider), isEmpty);
    },
  );

  test('stays when the same account is signed in to again', () async {
    final account = NotifierProvider<_Account, Client>(() => _Account(client));
    final container = ProviderContainer(
      overrides: [clientProvider.overrideWith((ref) => ref.watch(account))],
    );
    addTearDown(container.dispose);
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await container.read(startingChatsProvider.notifier).start(_sofia);
    container.read(messageDraftsProvider.notifier).set(_id, 'Hey');
    container.read(account.notifier).become(FakeMatrixClient());
    expect(container.read(startingChatsProvider), hasLength(1));
    await pumpEventQueue();
    expect(container.read(messageDraftsProvider), {_id: 'Hey'});
  });

  test('is the same place before and after', () async {
    final container = ProviderContainer(
      overrides: [
        clientProvider.overrideWithValue(client),
        prefsProvider.overrideWithValue(await _emptyPrefs()),
      ],
    );
    addTearDown(container.dispose);
    final starting = container.read(startingChatsProvider.notifier);
    expect(starting.isSame(_id, _id), isTrue);
    expect(starting.isSame(null, null), isTrue);
    expect(starting.isSame(_id, null), isFalse);
    await starting.start(_sofia);
    expect(starting.isSame(_id, _made), isTrue);
    expect(starting.isSame(_id, _lenaRoom), isFalse);
    expect(starting.isSame(_id, null), isFalse);
  });

  test('what was typed stays with its account', () async {
    final account = NotifierProvider<_Account, Client>(() => _Account(client));
    final container = ProviderContainer(
      overrides: [clientProvider.overrideWith((ref) => ref.watch(account))],
    );
    addTearDown(container.dispose);
    container.listen(startingChatsProvider, (_, _) {});
    await pumpEventQueue();
    container.read(messageDraftsProvider.notifier)
      ..set(_id, 'Hey')
      ..set(_lenaRoom, 'Hi');
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await container.read(startingChatsProvider.notifier).start(_sofia);
    container.read(account.notifier).become(FakeMatrixClient(me: '@b:b.org'));
    expect(container.read(startingChatsProvider), isEmpty);
    await pumpEventQueue();
    expect(container.read(messageDraftsProvider), {_lenaRoom: 'Hi'});

    container.read(account.notifier).become(client);
    expect(container.read(startingChatsProvider).single.failed, isTrue);
    await pumpEventQueue();
    expect(container.read(messageDraftsProvider), {
      _lenaRoom: 'Hi',
      _id: 'Hey',
    });
  });

  testWidgets('closing a failed one takes it away', (tester) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Hey');
    await tester.tap(find.byKey(const Key('starting_chat_close')));
    await step(tester);
    expect(find.byKey(_view), findsNothing);
    expect(find.byKey(_tile), findsNothing);
    expect(container.read(selectedRoomIdProvider), isNull);
    expect(container.read(messageDraftsProvider), isEmpty);
  });

  testWidgets('leaves whoever went to another chat there', (tester) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    final done = message(tester);
    await step(tester);
    container
        .read(splitViewProvider.notifier)
        .openFromList(spaceId: kHomeSpaceId, roomId: _lenaRoom);
    await step(tester);
    expect(find.byKey(_tile), findsOneWidget);
    gate.complete();
    await step(tester);
    expect(await done, _made);
    expect(container.read(selectedRoomIdProvider), _lenaRoom);
    expect(container.read(startingChatsProvider), isEmpty);
  });

  testWidgets('a refusal reaches whoever went to another chat', (tester) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    final done = message(tester);
    await step(tester);
    container
        .read(splitViewProvider.notifier)
        .openFromList(spaceId: kHomeSpaceId, roomId: _lenaRoom);
    await step(tester);
    gate.complete();
    await step(tester);
    expect(await done, isNull);
    expect(find.textContaining('Could not start a chat'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('so does one after trying again', (tester) async {
    client.refuse['create'] = FakeMatrixClient.forbidden();
    await pump(tester);
    await message(tester);
    await step(tester);
    final gate = client.createGate = Completer<void>();
    await tester.tap(find.byKey(const Key('starting_chat_retry')));
    await step(tester);
    container
        .read(splitViewProvider.notifier)
        .openFromList(spaceId: kHomeSpaceId, roomId: _lenaRoom);
    await step(tester);
    gate.complete();
    await step(tester);
    expect(find.textContaining('Could not start a chat'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('the cursor stays where it was', (tester) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    await tester.enterText(find.byKey(_field), 'Helo Sofia');
    tester.widget<TextField>(find.byKey(_field)).controller!.selection =
        const TextSelection.collapsed(offset: 3);
    gate.complete();
    await step(tester);
    final text = tester
        .widget<TextField>(find.byKey(const Key('composer_field')))
        .controller!;
    expect(text.text, 'Helo Sofia');
    expect(text.selection, const TextSelection.collapsed(offset: 3));
  });

  testWidgets('asking twice makes one chat', (tester) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    final first = message(tester);
    final second = message(tester);
    gate.complete();
    await step(tester);
    expect(await first, _made);
    expect(await second, _made);
    expect(client.created, hasLength(1));
  });

  testWidgets('stays in the second pane when it was moved there', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester);
    unawaited(message(tester));
    await step(tester);
    final split = container.read(splitViewProvider.notifier);
    split.openBeside(_lenaRoom);
    split.swap();
    await step(tester);
    expect(container.read(splitViewProvider).roomId, _id);
    split.swap();
    expect(container.read(selectedSpaceIdProvider), kHomeSpaceId);
    expect(container.read(selectedRoomIdProvider), _id);
    split.swap();
    gate.complete();
    await step(tester);
    expect(container.read(splitViewProvider).roomId, _made);
    expect(container.read(selectedRoomIdProvider), _lenaRoom);
  });

  testWidgets('on a phone the open chat does not slide in again', (
    tester,
  ) async {
    final gate = client.createGate = Completer<void>();
    await pump(tester, phone: true);
    unawaited(message(tester));
    await step(tester);
    expect(find.byKey(_view), findsOneWidget);
    expect(find.byKey(const Key('phone_chat_back')), findsOneWidget);
    expect(find.byType(PhoneCallStrip), findsOneWidget);
    final layer = tester.element(find.byKey(const Key('phone_chat')));
    gate.complete();
    await step(tester);
    expect(find.byKey(_view), findsNothing);
    expect(layer.mounted, isTrue);
    expect(find.byKey(const Key('phone_chat')), findsOneWidget);
    expect(container.read(selectedRoomIdProvider), _made);
  });
}

class _Account extends Notifier<Client> {
  _Account(this._first);

  final Client _first;

  @override
  Client build() => _first;

  void become(Client client) => state = client;
}

Future<SharedPreferences> _emptyPrefs() {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}
