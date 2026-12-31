// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Against the SDK's fake homeserver. The second half needs vodozemac's native
// library; see test/settings/encryption_setup_test.dart for
// HARDLINE_VODOZEMAC_LIB. It is loaded in the middle of a test on purpose:
// that is what "Try again" is about.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/hardline_client.dart';
import 'package:hardline/core/matrix/plain_sends.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/providers/matrix_tick_provider.dart';
import 'package:hardline/core/storage/hardline_store.dart';
import 'package:hardline/features/chat/message_item.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/timeline_provider.dart';
import 'package:hardline/features/rooms/room_list_provider.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/features/notifications/desktop_notifications.dart';
import 'package:hardline/features/notifications/message_notifications.dart';
import 'package:hardline/features/notifications/notification_content.dart';
import 'package:hardline/features/chat/export/chat_export.dart';
import 'package:hardline/features/chat/forwarding.dart';
import 'package:hardline/features/rooms/room_admin.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/encryption/utils/ssss_cache.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

const _roomId = '!1234:fakeServer.notExisting';
const _otherRoomId = '!5678:fakeServer.notExisting';
const _firstSync = '/client/v3/sync?filter=1234&timeout=0';
const _ignored =
    '/client/v3/user/%40test%3AfakeServer.notExisting/account_data/m.ignored_user_list';
const _alice = '@alice:example.com';

class _Notifications implements NotificationSink {
  final shown = <String>[];
  final cancelled = <String>[];

  @override
  Future<void> show(NotificationContent content) async =>
      shown.add(content.roomId);

  @override
  Future<void> cancelRoom(String roomId) async => cancelled.add(roomId);
}

void main() {
  final libraryPath = Platform.environment['HARDLINE_VODOZEMAC_LIB'];
  late HardlineClient client;

  setUpAll(() {
    Logs().level = Level.error;
    sqfliteFfiInit();
  });

  setUp(() async {
    client = HardlineClient(
      'hardline-test',
      httpClient: FakeMatrixApi(),
      database: await HardlineStore.init(
        name: 'hardline_client_test',
        connection: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        factory: databaseFactoryFfi,
        maxFileSize: 1024 * 1024,
      ),
    );
    FakeMatrixApi.client = client;
    await client.checkHomeserver(
      Uri.parse('https://fakeServer.notExisting'),
      checkWellKnown: false,
    );
    await client.init(
      newToken: 'abcd',
      newUserID: '@test:fakeServer.notExisting',
      newHomeserver: client.homeserver,
      newDeviceName: 'Hardline test',
      newDeviceID: 'GHTYAJCE',
    );
    // Nobody is ignored yet.
    FakeMatrixApi.currentApi!.api['GET']![_ignored] = (_) => {
      'errcode': 'M_NOT_FOUND',
      'error': 'Account data not found.',
    };
    await client.abortSync();
    FakeMatrixApi.calledEndpoints.clear();
  });

  tearDown(() => client.dispose(closeDatabase: true));

  Room room({required bool encrypted}) {
    final room = Room(id: _roomId, client: client);
    client.rooms
      ..removeWhere((other) => other.id == _roomId)
      ..add(room);
    if (encrypted) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.Encryption,
          content: {'algorithm': AlgorithmTypes.megolmV1AesSha2},
          senderId: '@alice:example.com',
          stateKey: '',
        ),
      );
    }
    return room;
  }

  /// Runs the next sync, which tells of the room.
  Future<void> sync({
    required bool encrypted,
    List<Object?> timeline = const [],
  }) async {
    final api = FakeMatrixApi.currentApi!.api['GET']!;
    final before = api[_firstSync]!;
    api[_firstSync] = (_) => {
      'next_batch': 'again',
      'rooms': {
        'join': {
          _roomId: {
            'state': {
              'events': [
                if (encrypted)
                  {
                    'type': EventTypes.Encryption,
                    'content': {'algorithm': AlgorithmTypes.megolmV1AesSha2},
                    'sender': _alice,
                    'state_key': '',
                    'event_id': r'$encryption',
                    'origin_server_ts': 1,
                  },
              ],
            },
            'timeline': {'events': timeline},
          },
        },
      },
    };
    try {
      await client.oneShotSync(timeout: Duration.zero);
      await client.abortSync();
    } finally {
      api[_firstSync] = before;
    }
    expect(client.prevBatch, isNotNull);
    expect(client.getRoomById(_roomId)?.encrypted, encrypted);
  }

  /// Ignores somebody. The SDK loads everything anew then, with [sync].
  Future<void> ignore() async {
    await client.ignoreUser(_alice, leaveRooms: false);
    await client.abortSync();
    expect(client.prevBatch, isNull);
  }

  /// Starts the app again before a first sync was through.
  Future<void> restart() async {
    final database = client.database;
    await client.dispose(closeDatabase: false);
    await database.clearCache();
    final api = FakeMatrixApi.currentApi!.api['GET']!;
    final before = api[_firstSync]!;
    api[_firstSync] = (_) => throw const SocketException('gone');
    client = HardlineClient(
      'hardline-test',
      httpClient: FakeMatrixApi(),
      database: database,
    );
    FakeMatrixApi.client = client;
    FakeMatrixApi.currentApi!.api['GET']![_firstSync] = (_) =>
        throw const SocketException('gone');
    await client.init(waitForFirstSync: false);
    await client.abortSync();
    FakeMatrixApi.currentApi!.api['GET']![_firstSync] = before;
    FakeMatrixApi.calledEndpoints.clear();
    expect(client.prevBatch, isNull);
    expect(client.rooms, isEmpty);
  }

  /// The room as a message on its way brings it in, with nothing known of it.
  /// Or as the first sync does, with [place].
  Future<Room> bareRoom({String place = ''}) async {
    await client.handleSync(
      SyncUpdate(
        nextBatch: place,
        rooms: RoomsUpdate(join: {_roomId: JoinedRoomUpdate()}),
      ),
    );
    return client.getRoomById(_roomId)!;
  }

  List<String> sent() => [
    for (final endpoint in FakeMatrixApi.calledEndpoints.keys)
      if (endpoint.contains('/send/')) endpoint,
  ];

  test('sends nothing in the clear in an encrypted room', () async {
    final secret = room(encrypted: true);
    expect(client.encryptionEnabled, isFalse);
    // Marked as not sent, and not tried again.
    await expectLater(
      secret.sendTextEvent('secret'),
      throwsA(isA<PlainSendRefused>()),
    );
    await expectLater(
      client.sendMessage(_roomId, EventTypes.Reaction, 'txn', {
        'm.relates_to': {
          'rel_type': RelationshipTypes.reaction,
          'event_id': r'$e',
          'key': 'x',
        },
      }),
      throwsA(isA<PlainSendRefused>()),
    );
    await expectLater(
      sendInTheClear(
        '!other:example.org',
        () => client.sendMessage(_roomId, EventTypes.Message, 'txn', {}),
      ),
      throwsA(isA<PlainSendRefused>()),
    );
    expect(sent(), isEmpty);
  });

  test('uploads no file in the clear for an encrypted room', () async {
    final secret = room(encrypted: true);
    final file = MatrixFile(bytes: utf8.encode('secret'), name: 'secret.txt');
    await expectLater(
      sendingFiles(secret, () => secret.sendFileEvent(file)),
      throwsA(isA<PlainSendRefused>()),
    );
    expect(
      FakeMatrixApi.calledEndpoints.keys.where((e) => e.contains('/upload')),
      isEmpty,
    );
    expect(sent(), isEmpty);
  });

  test('refuses a file that was sent before the room was encrypted', () async {
    await sendingFiles(room(encrypted: false), () async {
      expect(uploadsInTheClear(), isFalse);
    });
    final open = room(encrypted: false);
    await sendingFiles(open, () async {
      open.setState(
        StrippedStateEvent(
          type: EventTypes.Encryption,
          content: {'algorithm': AlgorithmTypes.megolmV1AesSha2},
          senderId: _alice,
          stateKey: '',
        ),
      );
      expect(uploadsInTheClear(), isTrue);
    });
  });

  test('lets a call end', () async {
    room(encrypted: true);
    for (final type in [
      EventTypes.CallReject,
      EventTypes.CallHangup,
      kDeclineEventType,
    ]) {
      await client.sendMessage(_roomId, type, 'txn', {'call_id': '1'});
    }
    expect(sent(), hasLength(3));
  });

  test('looks up no devices without the library', () async {
    await client.updateUserDeviceKeys(additionalUsers: {_alice});
    expect(
      FakeMatrixApi.calledEndpoints.keys,
      isNot(contains('/client/v3/keys/query')),
    );
  });

  test('sends what was confirmed', () async {
    final secret = room(encrypted: true);
    await sendInTheClear(
      _roomId,
      () => secret.sendTextEvent('hi', txid: 'confirmed'),
    );
    expect(sent().single, contains('/send/m.room.message/confirmed'));
  });

  test('leaves rooms that are not encrypted alone', () async {
    await room(encrypted: false).sendTextEvent('hi', txid: 'open');
    expect(sent().single, contains('/send/m.room.message/open'));
  });

  test('does not start the encryption without the library', () async {
    expect(await client.startEncryption(), isFalse);
    expect(client.encryptionEnabled, isFalse);
  });

  test('brings a room back encrypted after ignoring somebody', () async {
    room(encrypted: true);
    await ignore();
    expect(client.rooms, isEmpty);
    // Nothing on its way, but the room is needed.
    await expectLater(
      client.sendMessage(_roomId, EventTypes.Message, 'txn', {}),
      throwsA(isA<RoomNotKnownYet>()),
    );
    expect(client.getRoomById(_roomId)?.encrypted, isTrue);
    // The same again, before the sync.
    await ignore();
    expect((await bareRoom()).encrypted, isTrue);
    expect(sent(), isEmpty);
    // Stored as well, for the next start.
    final stored = await client.database.getSingleRoom(client, _roomId);
    expect(stored?.encrypted, isTrue);
  });

  test('does not bring back a room that was left', () async {
    final secret = room(encrypted: true);
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'left',
        rooms: RoomsUpdate(leave: {_roomId: LeftRoomUpdate()}),
      ),
    );
    expect(client.rooms, isNot(contains(secret)));
    // Two messages were on their way.
    for (final id in ['first', 'second']) {
      await expectLater(
        secret.sendTextEvent('secret', txid: id),
        throwsA(isA<PlainSendRefused>()),
      );
      expect(client.rooms.where((room) => room.id == _roomId), isEmpty);
    }
    expect(sent(), isEmpty);
  });

  test('shows a message written while the room is missing', () async {
    room(encrypted: false);
    final chat = TimelineController(client: client, roomId: _roomId);
    addTearDown(chat.dispose);
    await ignore();
    final sending = chat.send('hi');
    await chat.send('/op $_alice 50');
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(client.getRoomById(_roomId)?.lastEvent?.body, 'hi');
    expect(sent(), isEmpty);
    expect(
      FakeMatrixApi.calledEndpoints.keys.where((e) => e.contains('/state/')),
      isEmpty,
    );
    await sync(encrypted: false);
    await sending;
    expect(sent(), hasLength(1));
  });

  test('still shows a message that was not sent after the sync', () async {
    room(encrypted: false);
    final chat = TimelineController(client: client, roomId: _roomId);
    addTearDown(chat.dispose);
    await chat.start();
    // As if it could not be sent.
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(join: {_roomId: _failed(client)}),
      ),
    );
    await pumpEventQueue();
    expect(_bodies(chat), ['unsent']);
    for (final (id, limited) in [('new', true), ('newer', false)]) {
      await client.handleSync(
        SyncUpdate(
          nextBatch: id,
          rooms: RoomsUpdate(
            join: {
              _roomId: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  limited: limited,
                  events: [
                    MatrixEvent(
                      type: EventTypes.Message,
                      content: {'msgtype': 'm.text', 'body': id},
                      senderId: _alice,
                      eventId: id,
                      originServerTs: DateTime.now(),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      );
      await pumpEventQueue();
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(_bodies(chat), unorderedEquals(['unsent', 'new', 'newer']));
  });

  test('sends in the order things were written', () async {
    final before = room(encrypted: false);
    // On its way when somebody is ignored.
    final first = Completer<void>();
    before.sendingQueue.add(first);
    await ignore();
    await sync(encrypted: false);
    final second = client
        .getRoomById(_roomId)!
        .sendTextEvent('two', txid: 'two');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(sent(), isEmpty);
    first.complete();
    await second;
    expect(sent(), hasLength(1));
    expect(client.getRoomById(_roomId)!.sendingQueue, isEmpty);
  });

  test('changes no list while the rooms are missing', () async {
    room(encrypted: true);
    final container = ProviderContainer(
      overrides: [clientProvider.overrideWithValue(client)],
    );
    addTearDown(container.dispose);
    final names = <String?>[];
    container.listen(
      roomHeaderProvider(_otherRoomId).select((header) => header?.id),
      (_, id) => names.add(id),
    );
    client.rooms.add(Room(id: _otherRoomId, client: client));
    container.read(matrixTickProvider.notifier).bump();
    await container.pump();
    expect(names, [_otherRoomId]);
    final before = [...client.rooms];
    await ignore();
    // Only this one is there again.
    expect(await client.bringBack(_roomId), isTrue);
    expect(client.rooms, hasLength(1));
    expect(roomsToShow(client), before);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(names, [_otherRoomId]);
    // Now the other one turns out to be left.
    await sync(encrypted: true);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(names, [_otherRoomId, null]);
  });

  test('leaves notifications while the rooms are missing', () async {
    room(encrypted: true);
    SharedPreferences.setMockInitialValues({});
    final sink = _Notifications();
    final container = ProviderContainer(
      overrides: [
        clientProvider.overrideWithValue(client),
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
        notificationSinkProvider.overrideWithValue(sink),
        appFocusedProvider.overrideWithValue(() => false),
      ],
    );
    addTearDown(container.dispose);
    container.read(messageNotificationsProvider);
    final other = Room(id: _otherRoomId, client: client, notificationCount: 1);
    client.rooms.add(other);
    client.onNotification.add(
      Event(
        content: {'msgtype': MessageTypes.Text, 'body': 'hi'},
        type: EventTypes.Message,
        eventId: r'$hi',
        senderId: _alice,
        originServerTs: DateTime(2026),
        room: other,
      ),
    );
    await pumpEventQueue();
    expect(sink.shown, [_otherRoomId]);
    await ignore();
    expect(await client.bringBack(_roomId), isTrue);
    await pumpEventQueue();
    expect(sink.cancelled, isEmpty);
  });

  test('opens a chat again once the rooms are there', () async {
    room(encrypted: true);
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        clientProvider.overrideWithValue(client),
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
      ],
    );
    addTearDown(container.dispose);
    final chats = <TimelineController>[];
    container.listen(
      timelineControllerProvider(_roomId),
      (_, chat) => chats.add(chat),
      fireImmediately: true,
    );
    await pumpEventQueue();
    // As if it could not be sent.
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(join: {_roomId: _failed(client)}),
      ),
    );
    final file = Uri.parse('cache://file/failed');
    await client.database.storeFile(file, Uint8List.fromList([1, 2]), 0);
    await ignore();
    expect(await client.database.getFile(file), [1, 2]);
    // And another time before the rooms are back.
    await ignore();
    expect(await client.bringBack(_roomId), isTrue);
    expect(chats, hasLength(1));
    // Another one can be opened meanwhile.
    final opened = TimelineController(client: client, roomId: _roomId);
    addTearDown(opened.dispose);
    await opened.start();
    expect(opened.status, TimelineStatus.ready);
    await sync(encrypted: true);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    // The first one goes on with a room that is not the client's any more.
    expect(chats, hasLength(2));
    expect(_bodies(chats.last), ['unsent']);
  });

  test('shows an invite to a room that was brought back', () async {
    room(encrypted: true);
    await ignore();
    expect(await client.bringBack(_roomId), isTrue);
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'first',
        rooms: RoomsUpdate(invite: {_roomId: InvitedRoomUpdate()}),
      ),
    );
    await pumpEventQueue();
    expect(client.getRoomById(_roomId)?.membership, Membership.invite);
    Future<Room?> stored() => client.database.getSingleRoom(client, _roomId);
    final limit = DateTime.now().add(const Duration(seconds: 5));
    while ((await stored())?.membership != Membership.invite &&
        DateTime.now().isBefore(limit)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect((await stored())?.membership, Membership.invite);
  });

  test('knows that a message failed while the rooms were dropped', () async {
    final before = room(encrypted: false);
    SyncUpdate own(EventStatus status) => SyncUpdate(
      nextBatch: '',
      rooms: RoomsUpdate(join: {_roomId: _own(client, status)}),
    );
    before.sendingQueueEventsByTxId.add('failed');
    await client.handleSync(own(EventStatus.sending));
    // It fails after it was read, while the store is emptied.
    final ignoring = ignore();
    while (client.rooms.isNotEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    await client.handleSync(own(EventStatus.error));
    await ignoring;
    await pumpEventQueue();
    final stored = await client.database.getEventList(before);
    expect(stored.single.status, EventStatus.error);
  });

  test('reads no history past what was stored', () async {
    final before = room(encrypted: false)..prev_batch = 'before';
    final chat = TimelineController(client: client, roomId: _roomId);
    addTearDown(chat.dispose);
    await chat.start();
    expect(chat.canLoadMore, isTrue);
    await ignore();
    FakeMatrixApi.calledEndpoints.clear();
    await chat.loadMore(resume: true);
    await expectLater(
      collectForExport(before, ExportRange.last100),
      throwsA(isA<Exception>()),
    );
    expect(
      FakeMatrixApi.calledEndpoints.keys.where((e) => e.contains('/messages')),
      isEmpty,
    );
  });

  test('takes no page of history from before the rooms were dropped', () async {
    room(encrypted: false);
    final gate = Completer<http.Response>();
    final before = client.httpClient;
    client.httpClient = MockClient((_) => gate.future);
    final page = expectLater(
      client.getRoomEvents(_roomId, Direction.b, from: 'before'),
      throwsA(isA<RoomNotKnownYet>()),
    );
    client.httpClient = before;
    await ignore();
    gate.complete(http.Response('{"start": "before", "chunk": []}', 200));
    await page;
  });

  test('leaves the rows until another chat takes over', () async {
    room(encrypted: false);
    final chat = TimelineController(client: client, roomId: _roomId);
    addTearDown(chat.dispose);
    await chat.start();
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(
          join: {
            _roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  MatrixEvent(
                    type: EventTypes.Message,
                    content: {'msgtype': 'm.text', 'body': 'old'},
                    senderId: _alice,
                    eventId: r'$old',
                    originServerTs: DateTime.now(),
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(join: {_roomId: _failed(client)}),
      ),
    );
    await pumpEventQueue();
    expect(_bodies(chat), ['unsent', 'old']);
    await ignore();
    final taken = client.onLoadedAnew.first.then((_) => _bodies(chat));
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'first',
        rooms: RoomsUpdate(
          join: {
            _roomId: JoinedRoomUpdate(timeline: TimelineUpdate(limited: true)),
          },
        ),
      ),
    );
    expect(await taken, ['unsent', 'old']);
    expect(client.isReplacingRooms, isFalse);
  });

  test('keeps what is sent just while the store is emptied', () async {
    final before = room(encrypted: false);
    final file = Uri.parse('cache://file/failed');
    final ignoring = ignore();
    // After everything was read.
    while (client.rooms.isNotEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    await client.database.storeFile(file, Uint8List.fromList([1, 2]), 0);
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(join: {_roomId: _own(client, EventStatus.sending)}),
      ),
    );
    await ignoring;
    await pumpEventQueue();
    final stored = await client.database.getEventList(before);
    expect(stored.single.status, EventStatus.sending);
    expect(await client.database.getFile(file), [1, 2]);
  });

  test('puts what was sent meanwhile after what was there before', () async {
    room(encrypted: false);
    await ignore();
    MatrixEvent message(String id, {int? status}) => MatrixEvent(
      type: EventTypes.Message,
      content: {'msgtype': 'm.text', 'body': id},
      senderId: client.userID!,
      eventId: id,
      originServerTs: DateTime.now(),
      unsigned: {messageSendingStatusKey: ?status},
    );
    final sentNow = message(r'$new', status: EventStatus.sent.intValue);
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(
          join: {
            _roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(events: [sentNow]),
            ),
          },
        ),
      ),
    );
    await sync(
      encrypted: false,
      timeline: [message(r'$old').toJson(), message(r'$new').toJson()],
    );
    final stored = await client.database.getEventList(
      client.getRoomById(_roomId)!,
    );
    expect([for (final event in stored) event.eventId], [r'$new', r'$old']);
  });

  test('forwards into a room that is loaded anew', () async {
    final target = room(encrypted: false);
    final message = Event(
      content: {'msgtype': 'm.text', 'body': 'forwarded'},
      type: EventTypes.Message,
      eventId: r'$forwarded',
      senderId: _alice,
      originServerTs: DateTime(2026),
      room: target,
    );
    await ignore();
    final forwarding = forwardMessage(target, message);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(sent(), isEmpty);
    await sync(encrypted: false);
    await forwarding;
    expect(sent(), hasLength(1));
  });

  test('goes on when the store cannot be emptied', () async {
    room(encrypted: false);
    final store = client.database as HardlineStore;
    // Only a new file: the SDK also takes out old ones after each sync.
    await store.storeFile(
      Uri.parse('mxc://example.org/file'),
      Uint8List(1),
      DateTime.now().millisecondsSinceEpoch,
    );
    await store.connection.execute(
      'CREATE TRIGGER keep BEFORE DELETE ON hardline_files '
      "BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    final loaded = client.onLoadedAnew.first;
    await client.ignoreUser(_alice, leaveRooms: false);
    await loaded.timeout(const Duration(seconds: 15));
    await client.abortSync();
    expect(client.isLoadingAnew, isFalse);
  });

  test('waits for a file uploaded since the rooms were dropped', () async {
    final before = room(encrypted: false);
    await ignore();
    expect(await client.bringBack(_roomId), isTrue);
    final file = Completer<void>();
    before.sendingQueue.add(file);
    final text = client.getRoomById(_roomId)!.sendTextEvent('hi', txid: 'text');
    final queue = client.getRoomById(_roomId)!.sendingQueue;
    while (queue.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(queue.first, same(file));
    await sync(encrypted: false);
    await pumpEventQueue();
    expect(sent(), isEmpty);
    before.sendingQueue.remove(file);
    file.complete();
    await text;
    expect(sent(), hasLength(1));
  });

  test('knows what is on its way after ignoring two people', () async {
    final first = room(encrypted: false);
    await ignore();
    expect(await client.bringBack(_roomId), isTrue);
    final second = client.getRoomById(_roomId)!;
    expect(second, isNot(same(first)));
    second.sendingQueueEventsByTxId.add('waiting');
    await ignore();
    expect(await client.bringBack(_roomId), isTrue);
    expect(client.getRoomById(_roomId)!.sendingQueueEventsByTxId, ['waiting']);
  });

  test('takes no room apart that it does not know', () async {
    room(encrypted: true);
    await ignore();
    expect(await client.bringBack(_roomId), isTrue);
    await expectLater(RoomAdmin(client).dismantle(_roomId), throwsStateError);
    await expectLater(
      RoomAdmin(client).leave(_otherRoomId),
      throwsA(
        isA<StateError>().having((e) => e.message, 'why', l10n.syncNotReady),
      ),
    );
    expect(client.getRoomById(_roomId)?.membership, Membership.join);
  });

  test('keeps ignoring the first one when ignoring another', () async {
    // Already on the server, but no sync has told of it.
    FakeMatrixApi.currentApi!.api['GET']![_ignored] = (_) => {
      'ignored_users': {'@bob:example.com': <String, Object?>{}},
    };
    await ignore();
    expect(client.ignoredUsers, {_alice, '@bob:example.com'});
  });

  test('writes no roles before it knows them', () async {
    room(encrypted: true);
    await ignore();
    await expectLater(
      client.setRoomStateWithKey(_roomId, EventTypes.RoomPowerLevels, '', {
        'users': {client.userID!: 0},
      }),
      throwsA(isA<RoomNotKnownYet>()),
    );
    expect(
      FakeMatrixApi.calledEndpoints.keys.where((e) => e.contains('/state/')),
      isEmpty,
    );
  });

  test('does not bring back an invite as a joined room', () async {
    room(encrypted: true).membership = Membership.invite;
    await ignore();
    expect(await client.bringBack(_roomId), isFalse);
    expect(client.rooms, isEmpty);
  });

  test('does not bring back a room that turned out to be left', () async {
    room(encrypted: true);
    await ignore();
    // The first sync is read, but the SDK has not taken note of it yet.
    await client.handleSync(SyncUpdate(nextBatch: 'first'));
    await pumpEventQueue();
    expect(client.prevBatch, isNull);
    expect(await client.bringBack(_roomId), isFalse);
    expect(client.rooms, isEmpty);
  });

  for (final restarted in [false, true]) {
    test('takes out a room that was left while it was missing'
        '${restarted ? ', after a restart' : ''}', () async {
      if (restarted) {
        // Stored, but nothing says any more that it was brought back.
        await restart();
        await bareRoom(place: 'first');
      } else {
        room(encrypted: true);
        await ignore();
        await bareRoom();
      }
      await client.oneShotSync();
      await client.abortSync();
      expect(client.prevBatch, isNotNull);
      expect(client.getRoomById(_roomId), isNull);
      Future<Room?> stored() => client.database.getSingleRoom(client, _roomId);
      final limit = DateTime.now().add(const Duration(seconds: 5));
      while (await stored() != null && DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await stored(), isNull);
    });
  }

  test('waits after ignoring somebody if it was not encrypted', () async {
    // It may be by now.
    room(encrypted: false);
    await ignore();
    final sending = (await bareRoom()).sendTextEvent('hi', txid: 'open');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(sent(), isEmpty);
    await sync(encrypted: false);
    expect(await sending, isNotNull);
    expect(sent().single, contains('/send/m.room.message/open'));
  });

  test('waits with a message until the first sync', () async {
    await restart();
    final sending = (await bareRoom(
      place: 'first',
    )).sendTextEvent('hi', txid: 'open');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(sent(), isEmpty);
    await sync(encrypted: false);
    expect(await sending, isNotNull);
    expect(sent().single, contains('/send/m.room.message/open'));
  });

  test('uploads no file before it is known whether to encrypt it', () async {
    await restart();
    final bare = await bareRoom(place: 'first');
    final file = MatrixFile(bytes: utf8.encode('secret'), name: 'file.mp3');
    final sending = expectLater(
      sendingFiles(bare, () => bare.sendFileEvent(file)),
      throwsA(isA<PlainSendRefused>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await sync(encrypted: true);
    await sending;
    expect(
      FakeMatrixApi.calledEndpoints.keys.where((e) => e.contains('/upload')),
      isEmpty,
    );
    expect(sent(), isEmpty);
  });

  test('does not wait for the rooms of another account', () async {
    final before = room(encrypted: true);
    await client.clear();
    await expectLater(
      client.sendMessage(_roomId, EventTypes.Message, 'txn', {}),
      throwsA(isA<PlainSendRefused>()),
    );
    // Nor is what was on its way left for the next account to find.
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(join: {before.id: JoinedRoomUpdate()}),
      ),
    );
    expect(client.rooms, isEmpty);
    expect(sent(), isEmpty);
  });

  test(
    'encrypts once the library is there',
    skip: libraryPath == null,
    () async {
      expect(client.encryptionEnabled, isFalse);
      await vod.init(wasmPath: './', libraryPath: libraryPath!);
      final open = await _receive(client, _roomId);
      final other = await _receive(client, _otherRoomId);
      final chat = TimelineController(client: client, roomId: _roomId);
      await chat.start();
      expect(_bodies(chat), isNot(contains('from before')));
      // As a quote or the pinned banner looks it up.
      expect((await chat.fetchEvent(r'$locked'))?.type, EventTypes.Encrypted);
      // A sync comes by while nothing works.
      await client.updateUserDeviceKeys(additionalUsers: {_alice});
      final api = FakeMatrixApi.currentApi!.api['POST']!;
      final query = api['/client/v3/keys/query']!;
      // One of hers was blocked before.
      final known = (await client.queryKeys({_alice: []})).deviceKeys![_alice]!;
      final MapEntry(key: blocked, value: device) = known.entries.first;
      await client.database.storeUserDeviceKey(
        _alice,
        blocked,
        jsonEncode(device.toJson()),
        false,
        true,
        0,
      );
      await client.database.storeUserDeviceKeysInfo(_alice, false);
      var started = 0;
      final sub = client.onEncryptionStarted.listen((_) => started++);
      Future<Object?> account() async =>
          (await client.database.getClient(client.clientName))?['olm_account'];
      Object? identity(Object? request) {
        final body = jsonDecode(request! as String) as Map;
        return (body['device_keys'] as Map?)?['keys'];
      }

      // The answer gets lost, but the server may have the keys.
      Object? first;
      Future<SSSSCache?>? stored;
      api['/client/v3/keys/upload'] = (request) {
        // The app may end before there is an answer.
        stored ??= client.database.getSSSSCache(
          'hardline.half_published_account',
        );
        first ??= identity(request);
        throw const SocketException('gone');
      };
      expect(await client.startEncryption(), isFalse);
      expect(first, isNotNull);
      expect((await stored)?.content, isNotEmpty);
      expect(client.encryption, isNull);
      expect(await account(), isNull);
      // Kept for the next start as well, which would make another one.
      final half = await client.database.getSSSSCache(
        'hardline.half_published_account',
      );
      expect(half?.content, isNotEmpty);

      // The next one publishes the same, but cannot look up any devices.
      Object? second;
      List<String>? oneTime;
      Set<Object?>? taken;
      var renamed = false;
      api['/client/v3/keys/upload'] = (request) {
        second ??= identity(request);
        final body = jsonDecode(request! as String) as Map;
        oneTime ??= [
          for (final key in (body['one_time_keys'] as Map).values)
            (key as Map)['key'] as String,
        ];
        // Keys left from an earlier account are in the way.
        final names = (body['one_time_keys'] as Map).keys.toSet();
        taken ??= names;
        if (names.any(taken!.contains)) {
          throw MatrixException.fromJson({
            'errcode': 'M_UNKNOWN',
            'error': 'One time key ${names.first} already exists.',
          });
        }
        renamed = true;
        // They count as well.
        return {
          'one_time_key_counts': {'signed_curve25519': 1000},
        };
      };
      // Answers before the upload and after it, but not the lookup.
      var asked = 0;
      api['/client/v3/keys/query'] = (_) => asked++ < 2
          ? {
              'device_keys': {
                client.userID: {
                  client.deviceID: {
                    'user_id': client.userID,
                    'device_id': client.deviceID,
                    'algorithms': <String>[],
                    'keys': first,
                  },
                },
              },
            }
          : throw const SocketException('gone');
      expect(await client.startEncryption(), isFalse);
      expect(second, first);
      expect(renamed, isTrue);
      expect(await account(), isNotNull);
      // Not for only some of the people.
      expect(client.encryptionEnabled, isFalse);

      // Alice sent a room key before, and another one comes in meanwhile. The
      // server sends them only once.
      final sessions = [vod.GroupSession(), vod.GroupSession()];
      await client.handleSync(
        _roomKey(client.userID!, second, oneTime![0], sessions[0]),
      );
      api['/client/v3/keys/query'] = (request) {
        unawaited(
          client.handleSync(
            _roomKey(client.userID!, second, oneTime![1], sessions[1]),
          ),
        );
        return query(request);
      };
      expect(
        await Future.wait([client.startEncryption(), client.startEncryption()]),
        [true, true],
      );
      await pumpEventQueue();
      expect(started, 1);
      for (final session in sessions) {
        expect(
          await client.encryption!.keyManager.loadInboundGroupSession(
            _roomId,
            session.sessionId,
          ),
          isNotNull,
        );
      }
      final devices = client.userDeviceKeys[_alice]!.deviceKeys;
      expect(devices.keys, known.keys);
      expect(devices[blocked]!.blocked, isTrue);
      // What came before is read as well.
      final limit = DateTime.now().add(const Duration(seconds: 5));
      while (!_bodies(chat).contains('from before') &&
          DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(_bodies(chat), contains('from before'));
      expect(open.lastEvent?.body, 'from before');
      expect((await chat.fetchEvent(r'$locked'))?.body, 'from before');
      chat.dispose();
      expect(other.lastEvent?.body, 'from before');
      // Nor does it have to be open at that moment.
      final later = TimelineController(client: client, roomId: _otherRoomId);
      await later.start();
      expect(_bodies(later), contains('from before'));
      later.dispose();
      expect(client.encryptionEnabled, isTrue);
      expect(client.identityKey, isNotEmpty);

      await room(encrypted: true).sendTextEvent('secret', txid: 'later');
      expect(sent().single, contains('/send/m.room.encrypted/later'));

      await client.clear();
      expect(client.encryption, isNull);
      expect(client.encryptionEnabled, isFalse);
      await sub.cancel();
    },
  );

  test(
    'goes on with an account that was not published',
    skip: libraryPath == null,
    () async {
      // Loaded by the test before this one.
      final account = client.encryption!.pickledOlmAccount!;
      final database = client.database;
      await database.storeSSSSCache(
        'hardline.half_published_account',
        client.deviceID!,
        '',
        account,
      );
      await database.updateClient(
        '${client.homeserver}',
        'abcd',
        null,
        null,
        client.userID!,
        client.deviceID,
        null,
        null,
        null,
        null,
      );
      final key = client.fingerprintKey;
      await client.dispose(closeDatabase: false);
      FakeMatrixApi.calledEndpoints.clear();

      client = HardlineClient(
        'hardline-test',
        httpClient: FakeMatrixApi(),
        database: database,
      );
      FakeMatrixApi.client = client;
      await client.init(waitForFirstSync: false);
      expect(client.fingerprintKey, key);
      Future<String?> left() async => (await database.getSSSSCache(
        'hardline.half_published_account',
      ))?.content;
      final limit = DateTime.now().add(const Duration(seconds: 5));
      while (await left() != '' && DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await left(), isEmpty);
      final uploads = FakeMatrixApi.calledEndpoints['/client/v3/keys/upload']!;
      expect(uploads.any((body) => '$body'.contains('device_keys')), isTrue);
    },
  );

  test(
    'encrypts what is sent before the rooms are known',
    skip: libraryPath == null,
    () async {
      // Loaded by an earlier test.
      expect(client.encryptionEnabled, isTrue);
      final before = room(encrypted: true);
      await client.updateUserDeviceKeys(additionalUsers: {_alice});
      // As the SDK does while it stores a sync, with another one running that
      // cannot store what it found meanwhile.
      await client.database.transaction(() async {
        final other = Zone.root.run(
          () => client.updateUserDeviceKeys(additionalUsers: {_alice}),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await client
            .updateUserDeviceKeys(additionalUsers: {_alice})
            .timeout(const Duration(seconds: 5));
        unawaited(other);
      });
      // The first lookup of the devices fails.
      final posts = FakeMatrixApi.currentApi!.api['POST']!;
      final query = posts['/client/v3/keys/query']!;
      posts['/client/v3/keys/query'] = (_) =>
          throw const SocketException('gone');
      // The SDK still tries the sync that was started, after a while.
      final gets = FakeMatrixApi.currentApi!.api['GET']!;
      const later = '/client/v3/sync?filter=1234';
      gets[later] = (_) => throw const SocketException('gone');
      await ignore();
      // The SDK leaves this in the clear at first: the room is missing.
      final old = before.sendEvent(
        {'msgtype': 'm.text', 'body': 'secret'},
        txid: 'old',
        displayPendingEvent: false,
      );
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(sent(), isEmpty);
      // Not waited for without an end: the message can fail, as offline.
      await expectLater(
        client.firstSyncReceived,
        throwsA(isA<RoomNotKnownYet>()),
      );
      posts['/client/v3/keys/query'] = query;
      expect(await old, isNotNull);
      // For the devices everybody has now.
      expect(client.userDeviceKeys[_alice]?.outdated, isFalse);
      // Nor is anybody forgotten who is in another room.
      expect(client.userDeviceKeys[_alice]?.deviceKeys, isNotEmpty);
      await client.updateUserDeviceKeys();
      expect(client.userDeviceKeys[_alice]?.deviceKeys, isNotEmpty);
      // No sync was needed.
      expect(client.prevBatch, isNull);
      expect(sent().single, contains('/send/m.room.encrypted/old'));
      gets.remove(later);

      await restart();
      final sending = (await bareRoom(
        place: 'first',
      )).sendTextEvent('secret', txid: 'bare');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(sent(), isEmpty);
      await sync(encrypted: true);
      expect(await sending, isNotNull);
      expect(sent().single, contains('/send/m.room.encrypted/bare'));
    },
  );
}

/// A message that could not be sent.
JoinedRoomUpdate _failed(Client client) => _own(client, EventStatus.error);

JoinedRoomUpdate _own(Client client, EventStatus status) => JoinedRoomUpdate(
  timeline: TimelineUpdate(
    events: [
      MatrixEvent(
        type: EventTypes.Message,
        content: {'msgtype': 'm.text', 'body': 'unsent'},
        senderId: client.userID!,
        eventId: 'failed',
        originServerTs: DateTime.now(),
        unsigned: {
          messageSendingStatusKey: status.intValue,
          'transaction_id': 'failed',
        },
      ),
    ],
  ),
);

List<String> _bodies(TimelineController chat) => [
  for (final item in chat.items.whereType<MessageItem>()) item.event.body,
];

/// Has [client] receive an encrypted message, and stores its key.
Future<Room> _receive(HardlineClient client, String roomId) async {
  final outbound = vod.GroupSession();
  final key = vod.InboundGroupSession(outbound.sessionKey);
  await client.database.storeInboundGroupSession(
    roomId,
    key.sessionId,
    key.toPickleEncrypted(client.userID!.toPickleKey()),
    jsonEncode({
      'algorithm': AlgorithmTypes.megolmV1AesSha2,
      'room_id': roomId,
      'session_id': key.sessionId,
      'sender_key': 'alice',
    }),
    '{}',
    '{}',
    'alice',
    '{}',
  );
  await client.handleSync(
    SyncUpdate(
      nextBatch: 'next',
      rooms: RoomsUpdate(
        join: {
          roomId: JoinedRoomUpdate(
            timeline: TimelineUpdate(
              limited: false,
              events: [
                MatrixEvent(
                  type: EventTypes.Encrypted,
                  eventId: r'$locked',
                  senderId: '@alice:example.com',
                  originServerTs: DateTime(2026),
                  content: {
                    'algorithm': AlgorithmTypes.megolmV1AesSha2,
                    'session_id': key.sessionId,
                    'sender_key': 'alice',
                    'device_id': 'ALICE',
                    'ciphertext': outbound.encrypt(
                      jsonEncode({
                        'type': EventTypes.Message,
                        'room_id': roomId,
                        'content': {'msgtype': 'm.text', 'body': 'from before'},
                      }),
                    ),
                  },
                ),
              ],
            ),
          ),
        },
      ),
    ),
  );
  return client.getRoomById(roomId)!;
}

/// A sync in which Alice shares [session] with the device of [keys].
SyncUpdate _roomKey(
  String user,
  Object? keys,
  String oneTimeKey,
  vod.GroupSession session,
) {
  String key(String type) => (keys! as Map)['$type:GHTYAJCE'] as String;
  final account = vod.Account();
  final sealed = account
      .createOutboundSession(
        identityKey: vod.Curve25519PublicKey.fromBase64(key('curve25519')),
        oneTimeKey: vod.Curve25519PublicKey.fromBase64(oneTimeKey),
      )
      .encrypt(
        jsonEncode({
          'type': EventTypes.RoomKey,
          'content': {
            'algorithm': AlgorithmTypes.megolmV1AesSha2,
            'room_id': _roomId,
            'session_id': session.sessionId,
            'session_key': session.sessionKey,
          },
          'sender': _alice,
          'keys': {'ed25519': account.identityKeys.ed25519.toBase64()},
          'recipient': user,
          'recipient_keys': {'ed25519': key('ed25519')},
        }),
      );
  return SyncUpdate(
    nextBatch: '',
    toDevice: [
      BasicEventWithSender(
        type: EventTypes.Encrypted,
        senderId: _alice,
        content: {
          'algorithm': AlgorithmTypes.olmV1Curve25519AesSha2,
          'sender_key': account.identityKeys.curve25519.toBase64(),
          'ciphertext': {
            key('curve25519'): {
              'type': sealed.messageType,
              'body': sealed.ciphertext,
            },
          },
        },
      ),
    ],
  );
}
