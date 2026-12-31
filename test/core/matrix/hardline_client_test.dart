// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Against the SDK's fake homeserver. The second half needs vodozemac's native
// library; see test/settings/encryption_setup_test.dart for
// HARDLINE_VODOZEMAC_LIB. It is loaded in the middle of a test on purpose:
// that is what "Try again" is about.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/hardline_client.dart';
import 'package:hardline/core/matrix/plain_sends.dart';
import 'package:hardline/features/chat/message_item.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/encryption/utils/ssss_cache.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

const _roomId = '!1234:fakeServer.notExisting';
const _otherRoomId = '!5678:fakeServer.notExisting';
const _alice = '@alice:example.com';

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
      database: await MatrixSdkDatabase.init(
        'hardline_client_test',
        database: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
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

  /// Ignores somebody, which empties the list of rooms. The next sync is held
  /// back: it runs once the returned function is called, and tells of the room.
  Future<Future<void> Function()> ignore({required bool encrypted}) async {
    room(encrypted: encrypted);
    await client.ignoreUser(_alice, leaveRooms: false);
    await client.abortSync();
    expect(client.rooms, isEmpty);
    expect(client.prevBatch, isNull);
    return () async {
      final api = FakeMatrixApi.currentApi!.api['GET']!;
      const path = '/client/v3/sync?filter=1234&timeout=0';
      final before = api[path]!;
      api[path] = (_) => {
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
            },
          },
        },
      };
      try {
        await client.oneShotSync(timeout: Duration.zero);
        await client.abortSync();
      } finally {
        api[path] = before;
      }
      expect(client.prevBatch, isNotNull);
      expect(client.getRoomById(_roomId)?.encrypted, encrypted);
    };
  }

  /// The room as a message on its way brings it back.
  Future<Room> bareRoom() async {
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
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

  test('waits with a message until the rooms are there again', () async {
    final sync = await ignore(encrypted: false);
    final sending = (await bareRoom()).sendTextEvent('hi', txid: 'open');
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(sent(), isEmpty);
    await sync();
    expect(await sending, isNotNull);
    expect(sent().single, contains('/send/m.room.message/open'));
  });

  test('refuses it if the room turns out to be encrypted', () async {
    final sync = await ignore(encrypted: true);
    final sending = expectLater(
      (await bareRoom()).sendTextEvent('secret'),
      throwsA(isA<PlainSendRefused>()),
    );
    await sync();
    await sending;
    expect(sent(), isEmpty);
  });

  test('uploads no file while the rooms are missing', () async {
    final sync = await ignore(encrypted: true);
    final bare = await bareRoom();
    final file = MatrixFile(bytes: utf8.encode('secret'), name: 'secret.txt');
    final sending = expectLater(
      sendingFiles(bare, () => bare.sendFileEvent(file)),
      throwsA(isA<PlainSendRefused>()),
    );
    bool uploaded() =>
        FakeMatrixApi.calledEndpoints.keys.any((e) => e.contains('/upload'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(uploaded(), isFalse);
    await sync();
    await sending;
    expect(uploaded(), isFalse);
  });

  test('uploads it if the room is not encrypted', () async {
    final sync = await ignore(encrypted: false);
    final bare = await bareRoom();
    final file = MatrixFile(bytes: utf8.encode('open'), name: 'file.mp3');
    final sending = sendingFiles(bare, () => bare.sendFileEvent(file));
    await sync();
    expect(await sending, isNotNull);
    expect(sent(), hasLength(1));
  });

  test('sends in order what waited, but no call that is over', () async {
    final sync = await ignore(encrypted: false);
    await bareRoom();
    Future<String> send(
      String type,
      String txn, [
      Map<String, Object?>? body,
    ]) => client.sendMessage(_roomId, type, txn, body ?? {'body': 'hi'});
    final first = send(EventTypes.Message, '1');
    final call = expectLater(
      send(EventTypes.CallInvite, 'call', {'call_id': 'c'}),
      throwsA(isA<PlainSendRefused>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final second = send(EventTypes.Message, '2');
    await send(EventTypes.CallHangup, 'over', {'call_id': 'c'});
    await sync();
    await Future.wait([first, second, call]);
    expect(
      [for (final endpoint in sent()) endpoint.split('/').last],
      ['over', '1', '2'],
    );
  });

  test('does not wait for the rooms of another account', () async {
    await ignore(encrypted: true);
    Future<void> send() =>
        client.sendMessage(_roomId, EventTypes.Message, 'txn', {});
    final waiting = expectLater(send(), throwsA(isA<PlainSendRefused>()));
    await pumpEventQueue();
    await client.clear();
    await waiting;
    await expectLater(send(), throwsA(isA<PlainSendRefused>()));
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
    'encrypts what was sent while the rooms were missing',
    skip: libraryPath == null,
    () async {
      // Loaded by an earlier test.
      expect(client.encryptionEnabled, isTrue);
      final before = room(encrypted: true);
      final sync = await ignore(encrypted: true);
      // The SDK leaves this one in the clear: it no longer finds the room.
      final old = before.sendEvent(
        {'msgtype': 'm.text', 'body': 'secret'},
        txid: 'old',
        displayPendingEvent: false,
      );
      await pumpEventQueue();
      expect(client.rooms, isEmpty);
      final bare = await bareRoom();
      expect(bare.encrypted, isFalse);
      final sending = bare.sendTextEvent('secret', txid: 'bare');
      // As the SDK sends what makes up a direct call.
      final call = client.sendMessage(_roomId, EventTypes.CallAnswer, 'call', {
        'call_id': '1',
      });
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(sent(), isEmpty);
      await sync();
      expect(await old, isNotNull);
      expect(await sending, isNotNull);
      await call;
      expect(sent(), hasLength(3));
      for (final endpoint in sent()) {
        expect(endpoint, contains('/send/m.room.encrypted/'));
      }
    },
  );
}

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
