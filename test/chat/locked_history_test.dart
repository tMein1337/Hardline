// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Messages that arrived before this session had their keys, against the SDK's
// fake homeserver with real cryptography. Needs vodozemac's native library;
// see test/settings/encryption_setup_test.dart for HARDLINE_VODOZEMAC_LIB.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/key_backup.dart';
import 'package:hardline/features/chat/message_item.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/settings/encryption/encryption_setup.dart';
import 'package:hardline/features/settings/encryption/room_keys.dart';
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/encryption/utils/stored_inbound_group_session.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

// The account, its recovery key and its key backup are FakeMatrixApi's, from
// the SDK's tests.
const _recoveryKey =
    'EsT9 RzbW VhPW yqNp cC7j ViiW 5TZB LuY4 ryyv 9guN Ysmr WDPH';
const _backupPublicKey = 'GXYaxqhNhUK28zUdxOmEsFRguz+PzBsDlTLlF0O0RkM';
const _pickledOlmAccount =
    'huxcPifHlyiQsX7cZeMMITbka3hLeUT3ss6DLL6dV7knaD4wgAYK6gcWknkixnX8C5KMIyxzyt'
    'xiNqAOhDFRE5NsET8hr2dQ8OvXX7M95eQ7/3dPi7FkPUIbvneTSGgJYNDxJdHsDJ8OBHZ3Boq'
    'UJFDbTzFfVJjEzN4G9XQwPDafZ2p5WyerOK8Twj/rvk5N+ERmkt1XgVLQl66we/BO1ugTeM3Y'
    'pDHm5lTzFUitJGTIuuONsKG9mmzdAmVUJ9YIrSxwmOBdegbGA+LAl5acg5VOol3KxRgZUMJQR'
    'Q58zpBAs72oauHizv1QVoQ7uIUiCUeb9lym+TEjmApvhru/1CPHU90K5jHNZ57wb/4V9VsqBW'
    'uoNibzDWG35YTFLcx0o+1lrCIjm1QjuC0777G+L1HNw5wnppV3z/k0YujjuPS3wvOA30TjHg';
const _roomId = '!726s6s6q:example.com';
const _uploads = '/client/v3/room_keys/keys?version=5';

void main() {
  final libraryPath = Platform.environment['HARDLINE_VODOZEMAC_LIB'];

  group('messages from before the keys', skip: libraryPath == null, () {
    late Client client;
    late Directory files;

    setUpAll(() async {
      Logs().level = Level.error;
      await vod.init(wasmPath: './', libraryPath: libraryPath!);
      sqfliteFfiInit();
    });

    setUp(() async {
      files = await Directory.systemTemp.createTemp('hardline_locked_test');
      client = Client(
        'hardline-test',
        httpClient: FakeMatrixApi(),
        database: await MatrixSdkDatabase.init(
          'hardline_locked_test',
          database: await databaseFactoryFfi.openDatabase(
            inMemoryDatabasePath,
            options: OpenDatabaseOptions(singleInstance: false),
          ),
          sqfliteFactory: databaseFactoryFfi,
          fileStorageLocation: files.uri,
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
        newOlmAccount: _pickledOlmAccount,
      );
      await client.abortSync();
    });

    tearDown(() async {
      await client.dispose(closeDatabase: true);
      await files.delete(recursive: true);
    });

    Map<String, Object?> keyContent(vod.InboundGroupSession key) => {
      'algorithm': AlgorithmTypes.megolmV1AesSha2,
      'room_id': _roomId,
      'session_id': key.sessionId,
      'session_key': key.exportAtFirstKnownIndex(),
      'sender_key': client.identityKey,
      'forwarding_curve25519_key_chain': <String>[],
      'sender_claimed_keys': {'ed25519': client.fingerprintKey},
    };

    Future<void> giveKey(vod.InboundGroupSession key) =>
        client.encryption!.keyManager.setInboundGroupSession(
          _roomId,
          key.sessionId,
          client.identityKey,
          keyContent(key),
          forwarded: true,
        );

    /// Stores [count] messages this session has no key for, and returns it.
    Future<vod.InboundGroupSession> receiveLocked(int count) async {
      final outbound = vod.GroupSession();
      final key = vod.InboundGroupSession(outbound.sessionKey);
      final events = [
        for (var i = 0; i < count; i++)
          MatrixEvent(
            type: EventTypes.Encrypted,
            eventId: '\$locked$i',
            senderId: '@alice:example.com',
            originServerTs: DateTime(2026).add(Duration(minutes: i)),
            content: {
              'algorithm': AlgorithmTypes.megolmV1AesSha2,
              'session_id': key.sessionId,
              'sender_key': client.identityKey,
              'device_id': 'ALICE',
              'ciphertext': outbound.encrypt(
                jsonEncode({
                  'type': EventTypes.Message,
                  'room_id': _roomId,
                  'content': {'msgtype': 'm.text', 'body': 'message $i'},
                }),
              ),
            },
          ),
      ];
      await client.database.transaction(
        () => client.handleSync(
          SyncUpdate(
            nextBatch: 'next',
            rooms: RoomsUpdate(
              join: {
                _roomId: JoinedRoomUpdate(
                  timeline: TimelineUpdate(limited: false, events: events),
                ),
              },
            ),
          ),
        ),
      );
      return key;
    }

    test('keys not backed up move to a newer session', () async {
      final userId = client.userID!;
      final keys = client.encryption!.keyManager;
      final all = [
        // More than the SDK hands out at once.
        for (var i = 0; i < 60; i++)
          vod.InboundGroupSession(vod.GroupSession().sessionKey),
      ];
      _OldSession old() => _OldSession([
        // Damaged: it must not hold up the others.
        StoredInboundGroupSession(
          roomId: _roomId,
          sessionId: 'damaged',
          pickle: 'not a pickle',
          content: '{}',
          indexes: '{}',
          allowedAtIndex: '{}',
          senderKey: client.identityKey,
          senderClaimedKeys: '{}',
        ),
        for (final key in all)
          StoredInboundGroupSession(
            roomId: _roomId,
            sessionId: key.sessionId,
            pickle: key.toPickleEncrypted(userId.toPickleKey()),
            content: jsonEncode(keyContent(key)),
            indexes: '{}',
            allowedAtIndex: '{}',
            senderKey: client.identityKey,
            senderClaimedKeys: '{}',
          ),
      ]);
      bool has(vod.InboundGroupSession key) =>
          keys.getInboundGroupSession(_roomId, key.sessionId) != null;
      expect(
        await moveRoomKeys(from: old(), to: client, userId: '@other:x'),
        isFalse,
      );
      expect(all.any(has), isFalse);
      expect(
        await moveRoomKeys(from: old(), to: client, userId: userId),
        isTrue,
      );
      expect(all.every(has), isTrue);
    });

    void putInBackup(vod.InboundGroupSession key) {
      final (ciphertext, mac, ephemeral) = vod.PkEncryption.fromPublicKey(
        vod.Curve25519PublicKey.fromBase64(_backupPublicKey),
      ).encrypt(jsonEncode(keyContent(key))).toBase64();
      final path =
          '/client/v3/room_keys/keys/${Uri.encodeComponent(_roomId)}'
          '/${Uri.encodeComponent(key.sessionId)}?version=5';
      FakeMatrixApi.currentApi!.api['GET']![path] = (_) => {
        'first_message_index': 0,
        'forwarded_count': 0,
        'is_verified': true,
        'session_data': {
          'ephemeral': ephemeral,
          'ciphertext': ciphertext,
          'mac': mac,
        },
      };
    }

    Future<int> lockedInStore() async {
      final events = await client.database.getEventList(
        client.getRoomById(_roomId)!,
      );
      return events.where(isLocked).length;
    }

    int readable(TimelineController controller) => controller.items
        .whereType<MessageItem>()
        .where((item) => item.event.body.startsWith('message '))
        .length;

    test('older pages from the store are decrypted as well', () async {
      final key = await receiveLocked(120);
      expect(await lockedInStore(), 120);
      await giveKey(key);

      final controller = TimelineController(client: client, roomId: _roomId);
      await controller.start();
      await controller.loadMore();
      await controller.loadMore();
      expect(readable(controller), 120);
      expect(await lockedInStore(), 0);
      controller.dispose();
    });

    test('the recovery key unlocks the open chat', () async {
      putInBackup(await receiveLocked(30));
      final controller = TimelineController(client: client, roomId: _roomId);
      await controller.start();
      expect(await lockedInStore(), 30);

      await EncryptionSetup(
        client: client,
        askPassword: () async => null,
        askRecoveryKey: () async => null,
      ).signInWithRecoveryKey(_recoveryKey);
      final limit = DateTime.now().add(const Duration(seconds: 5));
      while (await lockedInStore() > 0 && DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await lockedInStore(), 0);
      expect(client.getRoomById(_roomId)!.lastEvent?.type, EventTypes.Message);
      controller.dispose();
    });

    test('replies loaded with a thread are decrypted as well', () async {
      const root = r'$root';
      final outbound = vod.GroupSession();
      final key = vod.InboundGroupSession(outbound.sessionKey);
      await receiveLocked(1);
      final controller = TimelineController(client: client, roomId: _roomId);
      await controller.start();

      Map<String, Object?> event(String id, Map<String, Object?> content) => {
        'type': content.containsKey('ciphertext')
            ? EventTypes.Encrypted
            : EventTypes.Message,
        'event_id': id,
        'sender': '@alice:example.com',
        'origin_server_ts': 1,
        'content': content,
      };
      final api = FakeMatrixApi.currentApi!.api['GET']!;
      final rooms = '/client/v3/rooms/${Uri.encodeComponent(_roomId)}';
      api['$rooms/event/${Uri.encodeComponent(root)}'] = (_) =>
          event(root, {'msgtype': 'm.text', 'body': 'root'});
      final relations =
          '/client/v1/rooms/${Uri.encodeComponent(_roomId)}'
          '/relations/${Uri.encodeComponent(root)}/m.thread';
      final reply = event(r'$reply', {
        'algorithm': AlgorithmTypes.megolmV1AesSha2,
        'session_id': key.sessionId,
        'sender_key': client.identityKey,
        'device_id': 'ALICE',
        'ciphertext': outbound.encrypt(
          jsonEncode({
            'type': EventTypes.Message,
            'room_id': _roomId,
            'content': {'msgtype': 'm.text', 'body': 'reply'},
          }),
        ),
        'm.relates_to': {'rel_type': 'm.thread', 'event_id': root},
      });
      api['$relations?limit=50'] = (_) => {
        'chunk': [reply],
      };
      await controller.loadThread(root);
      Iterable<String> bodies() => controller
          .threadItems(root)
          .whereType<MessageItem>()
          .map((item) => item.event.body);
      expect(bodies(), isNot(contains('reply')));

      await giveKey(key);
      await pumpEventQueue();
      expect(bodies(), contains('reply'));
      controller.dispose();
    });

    test('a backup that cannot be reached is asked again', () async {
      putInBackup(await receiveLocked(30));
      final ssss = client.encryption!.ssss.open();
      await ssss.unlock(keyOrPassphrase: _recoveryKey, postUnlock: false);
      await ssss.maybeCacheAll();
      final events = (await client.database.getEventList(
        client.getRoomById(_roomId)!,
      )).where(isLocked).toList();
      expect(events, hasLength(30));

      final api = FakeMatrixApi.currentApi!.api['GET']!;
      const version = '/client/v3/room_keys/version';
      final info = api[version];
      api[version] = (_) => throw const SocketException('offline');
      expect(await requestFromBackup(events), isFalse);

      api[version] = info!;
      final path = api.keys.singleWhere(
        (path) => path.contains(
          Uri.encodeComponent(events.first.content['session_id']! as String),
        ),
      );
      final stored = api[path]!;
      api[path] = (_) => throw const SocketException('offline');
      // Whoever asks meanwhile learns of the failure as well.
      expect(
        await Future.wait([
          requestFromBackup(events),
          requestFromBackup(events),
        ]),
        [false, false],
      );

      api[path] = stored;
      expect(await requestFromBackup(events), isTrue);
      final key = client.encryption!.keyManager.getInboundGroupSession(
        _roomId,
        events.first.content['session_id']! as String,
      );
      expect(key?.isValid, isTrue);
    });

    group('keys that are not backed up yet', () {
      Future<Set<String>> receiveKeys() async {
        final ids = <String>{};
        for (var i = 0; i < 120; i++) {
          final key = vod.InboundGroupSession(vod.GroupSession().sessionKey);
          await giveKey(key);
          ids.add(key.sessionId);
        }
        FakeMatrixApi.calledEndpoints.clear();
        return ids;
      }

      Set<Object?> uploaded() => {
        for (final body in FakeMatrixApi.calledEndpoints[_uploads] ?? const [])
          for (final room
              in (jsonDecode(body as String) as Map)['rooms'].values)
            ...(room['sessions'] as Map).keys,
      };

      test('are all sent', () async {
        final ssss = client.encryption!.ssss.open();
        await ssss.unlock(keyOrPassphrase: _recoveryKey, postUnlock: false);
        await ssss.maybeCacheAll();
        final ids = await receiveKeys();
        expect(await backUpRemainingKeys(client), isTrue);
        expect(uploaded(), containsAll(ids));
      });

      test('are reported when the backup cannot be opened', () async {
        await receiveKeys();
        expect(await backUpRemainingKeys(client), isFalse);
        expect(uploaded(), isEmpty);
      });
    });
  });
}

/// What an earlier session of the account left on this computer.
class _OldSession extends Fake implements DatabaseApi {
  _OldSession(this.waiting);

  final List<StoredInboundGroupSession> waiting;

  @override
  Future<List<StoredInboundGroupSession>>
  getInboundGroupSessionsToUpload() async => waiting.take(50).toList();

  @override
  Future<void> markInboundGroupSessionAsUploaded(
    String roomId,
    String sessionId,
  ) async => waiting.removeWhere((entry) => entry.sessionId == sessionId);
}
