// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/people/plain_chat.dart';
import 'package:hardline/features/people/starting_chats.dart';
import 'package:hardline/features/people/starting_groups.dart';
import 'package:hardline/features/settings/widgets/settings_layout.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/widgets/create_room_dialog.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' show EventTypes;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _made = '!created1:example.org';
const _space = '!space:example.org';
const _read = 'read $_made m.room.encryption';
const _encrypt = 'state $_made m.room.encryption';

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_space, space: true, levels: {client.me: 100});
  });

  Future<void> open(WidgetTester tester, {String? space}) async {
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
                onPressed: () => CreateRoomDialog.show(
                  context,
                  kind: CreateKind.room,
                  parentSpaceId: space,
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
    await tester.enterText(find.byType(TextField).first, 'Raid');
  }

  Future<void> create(WidgetTester tester) async {
    await tester.tap(find.text('Create'));
    await tester.pump();
  }

  /// Three tries, two seconds apart.
  Future<void> waitOut(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.pumpAndSettle();
  }

  Set<String> heldBack() => container.read(heldBackRoomsProvider);

  /// A create request whose answer is lost and whose room is on its way until
  /// the gate opens.
  Future<Completer<void>> lose(WidgetTester tester, {String? space}) async {
    final gate = client.arrivalGate = Completer<void>();
    client.loseCreated = true;
    await open(tester, space: space);
    await create(tester);
    await tester.pump(const Duration(seconds: 1));
    client
      ..loseCreated = false
      ..arrivalGate = null;
    return gate;
  }

  testWidgets('a room made encrypted just opens', (tester) async {
    await open(tester);
    await create(tester);
    await tester.pumpAndSettle();
    expect(find.byType(CreateRoomDialog), findsNothing);
    expect(container.read(selectedRoomIdProvider), _made);
    expect(client.calls, ['create Raid']);
    expect(heldBack(), isEmpty);
    expect(container.read(plainChatsProvider), isEmpty);
  });

  testWidgets('one made without encryption on purpose is not asked about', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byType(SettingsSwitchTile).last);
    await tester.pumpAndSettle();
    await create(tester);
    await tester.pumpAndSettle();
    expect(client.calls, ['create Raid']);
    expect(client.getRoomById(_made)!.encrypted, isFalse);
    expect(heldBack(), isEmpty);
    expect(container.read(plainChatsProvider), isEmpty);
  });

  testWidgets('left out without a word, the encryption is asked for again', (
    tester,
  ) async {
    client.dropsEncryption = true;
    await open(tester, space: _space);
    await create(tester);
    await tester.pumpAndSettle();
    expect(client.calls.take(3), ['create Raid', _read, _encrypt]);
    // Nobody finds it in the space before.
    expect(
      client.calls.indexWhere((call) => call.contains('m.space.child')),
      greaterThan(2),
    );
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(container.read(selectedRoomIdsProvider)[_space], _made);
    expect(container.read(plainChatsProvider), isEmpty);
  });

  for (final outright in [false, true]) {
    testWidgets('a homeserver that refuses it ${outright ? 'outright ' : ''}'
        'gets a room that says so', (tester) async {
      client
        ..dropsEncryption = !outright
        ..refusesEncryptedRooms = outright
        ..refuseLines[_encrypt] = FakeMatrixClient.forbidden();
      await open(tester);
      await create(tester);
      expect(heldBack(), {_made});
      await waitOut(tester);
      expect(container.read(selectedRoomIdProvider), _made);
      expect(
        container
            .read(plainChatsProvider)[(account: client.me, roomId: _made)]
            ?.reason,
        PlainChatReason.homeserver,
      );
      expect(heldBack(), isEmpty);
    });
  }

  testWidgets('a room is held back until sync says that it is encrypted', (
    tester,
  ) async {
    final gate = client.encryptionGate = Completer<void>();
    await open(tester);
    await create(tester);
    await tester.pumpAndSettle();
    expect(container.read(selectedRoomIdProvider), _made);
    expect(heldBack(), {_made});
    gate.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(heldBack(), isEmpty);
    expect(container.read(plainChatsProvider), isEmpty);
  });

  testWidgets('without an answer, trying again goes on with the same room', (
    tester,
  ) async {
    client
      ..dropsEncryption = true
      ..refuseLines[_read] = Exception('502');
    await open(tester);
    await create(tester);
    await waitOut(tester);
    expect(find.byType(CreateRoomDialog), findsOneWidget);
    expect(find.textContaining('502'), findsOneWidget);
    expect(heldBack(), {_made});

    client.refuseLines.clear();
    await create(tester);
    await waitOut(tester);
    expect(client.created, hasLength(1));
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(container.read(selectedRoomIdProvider), _made);
    // What asks in the background finds it settled.
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('without an answer, it is asked for after the dialog is closed', (
    tester,
  ) async {
    client
      ..dropsEncryption = true
      ..refuseLines[_read] = Exception('502');
    await open(tester);
    await create(tester);
    await waitOut(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(heldBack(), {_made});

    client.refuseLines.clear();
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(heldBack(), isEmpty);
  });

  testWidgets('a room whose answer got lost is found, not made twice', (
    tester,
  ) async {
    client
      ..dropsEncryption = true
      ..loseCreated = true;
    await open(tester);
    await create(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('504'), findsOneWidget);
    expect(heldBack(), {_made});

    await create(tester);
    await waitOut(tester);
    expect(client.created, hasLength(1));
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(container.read(selectedRoomIdProvider), _made);
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('trying again waits for a room that is still on its way', (
    tester,
  ) async {
    final gate = client.arrivalGate = Completer<void>();
    client.loseCreated = true;
    await open(tester);
    await create(tester);
    await tester.pump(const Duration(seconds: 1));
    await create(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(client.created, hasLength(1));
    gate.complete();
    await waitOut(tester);
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), _made);
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a lost room that comes after another was made is left', (
    tester,
  ) async {
    const second = '!created2:example.org';
    client.limitsNewRooms = true;
    final gate = await lose(tester);
    await create(tester);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(container.read(selectedRoomIdProvider), second);
    gate.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(client.calls, containsAll(['leave $_made', 'forget $_made']));
    expect(client.calls, isNot(contains('leave $second')));
  });

  testWidgets('a room settled after the dialog was closed joins its space', (
    tester,
  ) async {
    client
      ..dropsEncryption = true
      ..refuseLines[_read] = Exception('502');
    await open(tester, space: _space);
    await create(tester);
    await waitOut(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    bool inSpace() => client.calls.any((c) => c.contains('m.space.child'));
    expect(inSpace(), isFalse);
    client.refuseLines.clear();
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
    expect(inSpace(), isTrue);
  });

  testWidgets('a lost room does not hold back one made without encryption', (
    tester,
  ) async {
    client.refuse['create'] = Exception('504');
    await open(tester);
    await create(tester);
    await tester.pump(const Duration(seconds: 1));
    client.refuse.clear();
    await tester.tap(find.byType(SettingsSwitchTile).last);
    await tester.pumpAndSettle();
    await create(tester);
    await tester.pumpAndSettle();
    expect(container.read(selectedRoomIdProvider), _made);
    expect(heldBack(), isEmpty);
  });

  testWidgets('a lost room is not taken for one asked for differently', (
    tester,
  ) async {
    const second = '!created2:example.org';
    final gate = await lose(tester);
    await tester.enterText(find.byType(TextField).first, 'Raid 2');
    gate.complete();
    await tester.pump(const Duration(seconds: 1));
    await create(tester);
    await tester.pumpAndSettle();
    expect(container.read(selectedRoomIdProvider), second);
    expect(client.calls, contains('leave $_made'));
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('and is, once that is asked for again', (tester) async {
    final gate = await lose(tester);
    await tester.enterText(find.byType(TextField).first, 'Raid 2');
    gate.complete();
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField).first, 'Raid');
    await create(tester);
    await tester.pumpAndSettle();
    expect(client.created, hasLength(1));
    expect(container.read(selectedRoomIdProvider), _made);
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('closed while waiting for a lost room, it makes no other', (
    tester,
  ) async {
    await lose(tester);
    await create(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(CreateRoomDialog), findsNothing);
    await tester.pump(const Duration(seconds: 11));
    expect(client.created, hasLength(1));
  });

  testWidgets('the note does not come back once it was put away', (
    tester,
  ) async {
    client
      ..dropsEncryption = true
      ..refuseLines[_read] = Exception('502');
    await open(tester);
    await create(tester);
    await waitOut(tester);
    client.refuseLines
      ..clear()
      ..[_encrypt] = FakeMatrixClient.forbidden();
    await create(tester);
    await waitOut(tester);
    final notes = container.read(plainChatsProvider.notifier);
    notes.dismiss(container.read(plainChatsProvider).keys.single);
    await tester.pump(const Duration(seconds: 15));
    client.synced();
    await tester.pump(const Duration(seconds: 3));
    expect(container.read(plainChatsProvider), isEmpty);
  });

  testWidgets('of two rooms, the space gets the one asked for last', (
    tester,
  ) async {
    const second = '!created2:example.org';
    final gate = await lose(tester, space: _space);
    gate.complete();
    await tester.pump(const Duration(seconds: 1));
    client
      ..dropsEncryption = true
      ..refuse['read'] = Exception('502')
      ..refuse['leave'] = Exception('502');
    await tester.enterText(find.byType(TextField).first, 'Raid 2');
    await create(tester);
    await waitOut(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    client.refuse.clear();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 30));
      client.synced();
      await tester.pump(const Duration(seconds: 3));
    }
    expect(client.calls, contains('leave $_made'));
    final added = client.calls.where((call) => call.contains('m.space.child'));
    expect(added, ['state $_space m.space.child $second']);
  });

  testWidgets('of two lost rooms, the one asked for last is kept', (
    tester,
  ) async {
    const second = '!created2:example.org';
    final first = await lose(tester, space: _space);
    final gate = client.arrivalGate = Completer<void>();
    client.loseCreated = true;
    await tester.enterText(find.byType(TextField).first, 'Raid 2');
    await create(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    first.complete();
    gate.complete();
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 30));
      client.synced();
      await tester.pump(const Duration(seconds: 1));
    }
    expect(client.calls, contains('leave $_made'));
    expect(client.calls.where((call) => call.contains('m.space.child')), [
      'state $_space m.space.child $second',
    ]);
  });

  testWidgets('a room is settled after switching accounts and back', (
    tester,
  ) async {
    client
      ..dropsEncryption = true
      ..refuseLines[_read] = Exception('502');
    await open(tester);
    await create(tester);
    await waitOut(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    client.refuseLines.clear();
    void use(FakeMatrixClient other) => container.updateOverrides([
      prefsProvider.overrideWithValue(container.read(prefsProvider)),
      clientProvider.overrideWithValue(other),
    ]);
    // Waits for a sync by then, which that client never has.
    await tester.pump(const Duration(seconds: 16));
    use(FakeMatrixClient(me: '@other:example.org'));
    await tester.pump(const Duration(seconds: 1));
    use(client);
    await tester.pump(const Duration(seconds: 30));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
    expect(client.getRoomById(_made)!.encrypted, isTrue);
    expect(heldBack(), isEmpty);
  });

  testWidgets('a client that cannot encrypt makes no encrypted room', (
    tester,
  ) async {
    client.canEncrypt = false;
    await open(tester);
    await create(tester);
    expect(client.created, isEmpty);
    expect(find.text(l10n.encryptionUnavailableBuild), findsOneWidget);
    await tester.tap(find.byType(SettingsSwitchTile).last);
    await tester.pumpAndSettle();
    await create(tester);
    await tester.pumpAndSettle();
    expect(client.created, hasLength(1));
  });

  testWidgets('closed while waiting, a lost room still joins its space', (
    tester,
  ) async {
    final gate = await lose(tester, space: _space);
    await create(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 11));
    gate.complete();
    await tester.pump(const Duration(seconds: 16));
    client.synced();
    await tester.pump(const Duration(seconds: 1));
    expect(client.calls, contains('state $_space m.space.child $_made'));
  });

  testWidgets('a lost room is found by the client that comes after', (
    tester,
  ) async {
    client.refuse['create'] = Exception('504');
    await open(tester);
    await create(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // The one of before does not sync any more.
    final next = FakeMatrixClient();
    container.updateOverrides([
      prefsProvider.overrideWithValue(container.read(prefsProvider)),
      clientProvider.overrideWithValue(next),
    ]);
    await tester.pump(const Duration(seconds: 1));
    next.addRoom(_made, creator: next.me);
    next.state(_made, EventTypes.RoomCreate, {
      'room_version': '10',
      kRoomRequestKey: container
          .read(startingGroupsProvider)
          .asked
          .single
          .request,
    });
    next.synced();
    await tester.pump(const Duration(seconds: 1));
    expect(heldBack(), {_made});
    await tester.pump(const Duration(seconds: 16));
    next.synced();
    await tester.pump(const Duration(seconds: 1));
    expect(next.getRoomById(_made)!.encrypted, isTrue);
    expect(heldBack(), isEmpty);
  });
}
