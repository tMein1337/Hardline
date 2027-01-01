// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../../features/voice/matrix_rtc_membership.dart';
import '../storage/nested_transactions.dart';
import 'plain_sends.dart';

/// The SDK's client, for when the encryption library did not load.
///
/// The SDK then sends into encrypted rooms in the clear, and could only
/// encrypt again after a restart.
class HardlineClient extends Client {
  HardlineClient(
    super.clientName, {
    required super.database,
    super.supportedLoginTypes,
    super.httpClient,
    super.logLevel,
    super.importantStateEvents,
    super.verificationMethods,
    super.nativeImplementations,
  }) {
    _listening;
  }

  /// Started by [startEncryption]. The SDK keeps its own to itself.
  Encryption? _late;

  /// Where the store keeps an account whose keys may be published, although
  /// that failed. Another one for the same device would not be accepted by
  /// others. Among the secrets, which go when the session ends.
  static const _halfPublished = 'hardline.half_published_account';

  Future<String?> _halfPublishedAccount(String? device) async {
    final stored = await database.getSSSSCache(_halfPublished);
    final account = stored?.keyId == device ? stored?.content : null;
    return account == null || account.isEmpty ? null : account;
  }

  /// Whether [userDeviceKeys] is what the store had, see [_lookUpDevices].
  bool _devicesReloaded = false;

  bool _closed = false;

  @override
  Encryption? get encryption =>
      _late ?? (Zone.current[_startingKey] as Encryption?) ?? super.encryption;

  /// What only [_lookUpDevices] sees yet: it needs the encryption, and nothing
  /// is to be sent before it is done.
  final _startingKey = Object();

  /// Fires when [startEncryption] has: what is loaded can be decrypted now.
  Stream<void> get onEncryptionStarted => _started.stream;
  final _started = StreamController<void>.broadcast();

  Future<bool>? _starting;

  /// A server that never answers would keep [_starting] going for good.
  static const _requestLimit = Duration(seconds: 40);

  /// The part of [_starting] that [dispose] has to wait for.
  Future<void>? _storing;

  /// Starts the encryption of a session that was opened without, once the
  /// library is there. False when that did not work: nothing is encrypted or
  /// read then, as before.
  Future<bool> startEncryption() =>
      _starting ??= _start().whenComplete(() => _starting = _storing = null);

  Future<bool> _start() async {
    if (encryption != null) return encryptionEnabled;
    if (!isLogged()) return false;
    final (user, device) = (userID, deviceID);
    bool gone() =>
        _closed || !isLogged() || userID != user || deviceID != device;
    if (!await _loadMembers(gone) || gone()) return false;
    return await _finish(gone);
  }

  /// Loads whom to look up. The SDK does that as well, but asks for one room
  /// after the other, which can take longer than the lookup may. False without
  /// a connection.
  Future<bool> _loadMembers(bool Function() gone) async {
    for (final room in _encryptedRooms) {
      if (gone()) return false;
      try {
        await room
            .requestParticipants([Membership.join, Membership.invite], true)
            .timeout(_requestLimit);
      } catch (error) {
        debugPrint('Could not load the members of ${room.id}: $error');
        // One large room may take too long. All of them would without a
        // connection.
        if (error is! MatrixException && !await _isReachable()) return false;
      }
    }
    return true;
  }

  Future<bool> _isReachable() async {
    try {
      await getTokenOwner().timeout(const Duration(seconds: 10));
      return true;
    } catch (_) {
      return false;
    }
  }

  List<Room> get _encryptedRooms => [
    for (final room in rooms)
      if (room.encrypted && room.membership == Membership.join) room,
  ];

  Future<bool> _finish(bool Function() gone) async {
    final loading = _loadAccount(gone);
    _storing = loading;
    final started = await loading;
    if (started == null) return false;
    final known = await runZoned(
      _lookUpDevices,
      zoneValues: {_startingKey: started},
    );
    if (known && !gone()) {
      try {
        // Between two syncs, which are transactions as well: nobody would read
        // an event that saw no encryption, but is delivered when there is one.
        await database.transaction(() async {
          await Future<void>.delayed(Duration.zero);
          if (gone()) return;
          _late = started;
          // Not before: some of it has to be answered.
          await _readUnread(started);
        });
      } catch (error) {
        debugPrint('Could not start the encryption: $error');
      }
    }
    if (_late != started) {
      await started.dispose();
      return false;
    }
    try {
      await (_storing = _catchUp(started));
    } catch (error) {
      // The encryption runs all the same.
      debugPrint('Could not catch up: $error');
    }
    _started.add(null);
    return true;
  }

  /// Looks up whose devices changed meanwhile, and reads the newest messages.
  Future<void> _catchUp(Encryption started) async {
    if (await _markChanged()) {
      unawaited(
        updateUserDeviceKeys().catchError(
          (Object error) => debugPrint('Could not look up devices: $error'),
        ),
      );
    }
    for (final room in rooms.toList()) {
      final last = room.lastEvent;
      if (last == null || last.type != EventTypes.Encrypted) continue;
      final readable = await started.decryptRoomEvent(last);
      if (identical(room.lastEvent, last)) room.lastEvent = readable;
    }
  }

  /// Has those of [_changed] looked up again, if there are any: the lookup
  /// they changed during took them for current, and stored that.
  Future<bool> _markChanged() async {
    final changed = _changed.toList();
    _changed.clear();
    for (final id in changed) {
      final list = userDeviceKeys[id];
      if (list == null) continue;
      list.outdated = true;
      await database.storeUserDeviceKeysInfo(id, true);
    }
    return changed.isNotEmpty;
  }

  /// Whose devices changed meanwhile was noted, but not looked up.
  Future<bool> _lookUpDevices() async {
    try {
      if (!_devicesReloaded) {
        // The SDK left them out at the start, unable to check them. Without
        // them, it would forget which ones were verified or blocked.
        final stored = await database.getUserDeviceKeys(this);
        // All of them: a change noted just now may not be stored yet.
        for (final list in stored.values) {
          list.outdated = true;
        }
        userDeviceKeys
          ..clear()
          ..addAll(stored);
        _devicesReloaded = true;
      }
      // Another try goes on with what the last one was still waiting for.
      userDeviceKeys[userID]?.outdated = true;
      await _markChanged();
      // It asks for the members that did not load once more, room by room.
      // Named, or the SDK would forget those in a room whose members did not
      // load, with which devices were blocked.
      await updateUserDeviceKeys(
        additionalUsers: {
          for (final MapEntry(key: id, value: list) in userDeviceKeys.entries)
            if (list.outdated) id,
          // The SDK keeps whom it found first, also when a room was missing.
          for (final room in _encryptedRooms)
            for (final member in room.getParticipants([
              Membership.join,
              Membership.invite,
            ]))
              // Naming one asks for it again.
              if (userDeviceKeys[member.id]?.outdated != false) member.id,
        },
      ).timeout(const Duration(minutes: 5));
    } catch (error) {
      // Others may be missing, even if we are not.
      debugPrint('Could not look up devices: $error');
      return false;
    }
    // The SDK does not say whether a lookup worked. Our own list tells.
    return userDeviceKeys[userID]?.outdated == false;
  }

  /// What came in before there was an encryption to read it. The server sends
  /// it only once, and there may be room keys in it.
  final _unread = <ToDeviceEvent>[];

  /// Whose devices changed since [_lookUpDevices] began.
  final _changed = <String>{};

  late final _listening = [
    // Read or not, it comes by here.
    onToDeviceEvent.stream.listen((event) {
      if (event.type == EventTypes.Encrypted && encryption == null) {
        _unread.add(event);
      }
    }),
    onCancelSendEvent.stream.listen((id) => _sentMeanwhile?.add(id)),
    onSync.stream.listen((update) {
      _checkBroughtBack(update);
      if (_starting != null) _changed.addAll(update.deviceLists?.changed ?? []);
    }),
  ];

  Future<void> _readUnread(Encryption started) async {
    while (_unread.isNotEmpty) {
      try {
        await started.handleToDeviceEvent(
          await started.decryptToDeviceEvent(_unread.removeAt(0)),
        );
      } catch (error) {
        debugPrint('Could not read what came before: $error');
      }
    }
  }

  /// The encryption with the account of this device. Null when that failed.
  Future<Encryption?> _loadAccount(bool Function() gone) async {
    final started = Encryption(client: this);
    try {
      final stored = await database.getClient(clientName);
      var account = stored?['olm_account'] as String?;
      if (account == null) {
        account = await _publishAccount(started);
        // Published, so it must not get lost.
        if (_closed || !gone()) {
          await database.updateClientKeys(account);
          await database.storeSSSSCache(_halfPublished, '', '', '');
          _publishLater = false;
        }
      }
      // Throws while the library is not there.
      await started.init(account);
      if (!gone() && started.enabled) return started;
    } catch (error) {
      debugPrint('Could not start the encryption: $error');
    }
    await started.dispose();
    return null;
  }

  /// Makes an account for this device, or takes [_halfPublishedAccount], and
  /// publishes its keys.
  Future<String> _publishAccount(Encryption started) async {
    final manager = started.olmManager;
    final device = deviceID!;
    final half = await _halfPublishedAccount(device);
    // Throws when the homeserver does not answer what is asked for next. Once
    // the keys are out, others send room keys that could not be received.
    await queryKeys({userID!: []}).timeout(_requestLimit);
    Object? failure;
    Future<String> keep() async {
      final account = manager.pickledOlmAccount;
      if (account == null) throw failure ?? StateError('No account');
      await database.storeSSSSCache(_halfPublished, device, '', account);
      return account;
    }

    // Nobody could use the keys if the app ended before they were stored.
    _beforeUpload = keep;
    try {
      // Publishes a new one by itself.
      await manager.init(olmAccount: half, deviceId: device);
    } catch (error) {
      failure = error;
    } finally {
      _beforeUpload = null;
    }

    if (half == null) {
      if (failure == null) return manager.pickledOlmAccount!;
      await keep();
    }
    final done = await _publishAgain(started, keep, upload: half != null);
    // An upload makes further keys.
    final account = await keep();
    if (!done) throw failure ?? StateError('The keys were not accepted');
    return account;
  }

  Future<void> Function()? _beforeUpload;

  @override
  Future<Map<String, int>> uploadKeys({
    MatrixDeviceKeys? deviceKeys,
    Map<String, Object?>? fallbackKeys,
    Map<String, Object?>? oneTimeKeys,
  }) async {
    await _beforeUpload?.call();
    Future<Map<String, int>> upload(Map<String, Object?>? oneTimeKeys) => super
        .uploadKeys(
          deviceKeys: deviceKeys,
          fallbackKeys: fallbackKeys,
          oneTimeKeys: oneTimeKeys,
        )
        .timeout(_requestLimit);
    try {
      return await upload(oneTimeKeys);
    } on MatrixException catch (error) {
      // A new account counts its keys from the start again, and the server may
      // still have some of an earlier one. The names are free to choose.
      if (oneTimeKeys == null ||
          !error.errorMessage.contains('already exists')) {
        rethrow;
      }
      // Always the same one for the same key, or two people could get it.
      return upload({
        for (final MapEntry(key: name, :value) in oneTimeKeys.entries)
          if (value case {'key': final String key})
            '$name${key.replaceAll(RegExp('[^A-Za-z0-9]'), '')}': value,
      });
    }
  }

  /// Whether the keys of [started] are published, after another [upload]. That
  /// makes further keys, which [keep] has to store before.
  Future<bool> _publishAgain(
    Encryption started,
    Future<void> Function() keep, {
    bool upload = true,
  }) async {
    final (user, device) = (userID!, deviceID!);
    if (upload) {
      _beforeUpload = keep;
      try {
        final done = await started.olmManager.uploadKeys(
          uploadDeviceKeys: true,
          updateDatabase: false,
        );
        if (done) return true;
      } catch (error) {
        debugPrint('Could not publish the keys: $error');
      } finally {
        _beforeUpload = null;
      }
    }
    // The SDK goes by a count, which is off when the server has keys left from
    // an earlier account.
    try {
      final published = (await queryKeys({
        user: [],
      }).timeout(_requestLimit)).deviceKeys?[user];
      return published?[device]?.keys['ed25519:$device'] ==
          started.fingerprintKey;
    } catch (error) {
      debugPrint('Could not ask for the published keys: $error');
      return false;
    }
  }

  /// Goes on with an account that [startEncryption] could not publish. The SDK
  /// would make another one, and end the session if that fails.
  @override
  Future<void> init({
    String? newToken,
    DateTime? newTokenExpiresAt,
    String? newRefreshToken,
    Uri? newHomeserver,
    String? newUserID,
    String? newDeviceName,
    String? newDeviceID,
    String? newOlmAccount,
    String? newOidcClientId,
    bool waitForFirstSync = true,
    bool waitUntilLoadCompletedLoaded = true,
    void Function()? onMigration,
    void Function(InitState)? onInitStateChanged,
  }) async {
    if (newToken == null && !isLogged()) {
      final stored = await database.getClient(clientName);
      final half = await _halfPublishedAccount(stored?['device_id'] as String?);
      if (stored?['olm_account'] == null) newOlmAccount ??= half;
      _publishLater = half != null;
    }
    await super.init(
      newToken: newToken,
      newTokenExpiresAt: newTokenExpiresAt,
      newRefreshToken: newRefreshToken,
      newHomeserver: newHomeserver,
      newUserID: newUserID,
      newDeviceName: newDeviceName,
      newDeviceID: newDeviceID,
      newOlmAccount: newOlmAccount,
      newOidcClientId: newOidcClientId,
      waitForFirstSync: waitForFirstSync,
      waitUntilLoadCompletedLoaded: waitUntilLoadCompletedLoaded,
      // ignore: deprecated_member_use
      onMigration: onMigration,
      onInitStateChanged: onInitStateChanged,
    );
    // The app ended before a first sync was through, as [clearCache] asks for.
    if (newToken != null || !isLogged() || knowsRooms(this)) return;
    _drops++;
    unawaited(_lookUpAnew());
  }

  /// Whether [init] has found a [_halfPublishedAccount]. Published after the
  /// next sync, or the one after that.
  bool _publishLater = false;

  Future<void> _finishPublishing() async {
    final running = _late ?? super.encryption;
    if (running == null || !running.enabled) return;
    Future<void> keep() async {
      if (!identical(encryption, running)) return;
      if (running.pickledOlmAccount case final account?) {
        await database.updateClientKeys(account);
      }
    }

    try {
      final done = await _publishAgain(running, keep);
      if (!identical(encryption, running)) return;
      await keep();
      if (!done) return;
      await database.storeSSSSCache(_halfPublished, '', '', '');
      _publishLater = false;
    } catch (error) {
      debugPrint('Could not finish publishing the keys: $error');
    }
  }

  /// Not without the library. No signature can be checked then, and the SDK
  /// would drop every device it asks about, with what was verified.
  ///
  /// Runs after every sync.
  @override
  Future<void> updateUserDeviceKeys({Set<String>? additionalUsers}) async {
    if (encryption == null) return;
    if (_publishLater) await _finishPublishing();
    // One after the other: the SDK empties the lists while it reads them, and
    // would forget which devices were blocked.
    final members = await _membersAnew();
    final before = _lookup;
    final done = Completer<void>();
    _lookup = Future.wait([before, done.future]);
    // Not while a sync is stored, when the SDK looks up as well: the one
    // before may be waiting for that to end.
    final store = database;
    if (store is! JoinsNestedTransactions || !store.isInTransaction) {
      await before;
    }
    try {
      await _updateUserDeviceKeys(additionalUsers, members);
    } finally {
      done.complete();
    }
  }

  /// Done once every lookup so far is.
  Future<void> _lookup = Future.value();

  /// Everybody in the encrypted rooms, if they were loaded anew. The SDK
  /// gathered them while there were no rooms, and does so only once. Loaded
  /// first, as it may take long.
  Future<Set<String>?> _membersAnew() async {
    if (!knowsRooms(this) || _lookedUpAfter == _drops) return null;
    final members = <String>{};
    for (final room in _encryptedRooms) {
      try {
        final found = await room.requestParticipants([
          Membership.join,
          Membership.invite,
        ], true);
        members.addAll(found.map((member) => member.id));
      } catch (error) {
        debugPrint('Could not load the members of ${room.id}: $error');
      }
    }
    return members;
  }

  Future<void> _updateUserDeviceKeys(
    Set<String>? additionalUsers,
    Set<String>? members,
  ) async {
    if (encryption == null || !isLogged()) return;
    final (known, drops) = (knowsRooms(this), _drops);
    final anew = known && _lookedUpAfter != drops;
    // May have been looked up before the sync, which names no changes. Or
    // before the app was started again.
    if (anew || !known) userDeviceKeys[userID]?.outdated = true;
    await runZoned(
      () => super.updateUserDeviceKeys(
        // The SDK forgets whoever is in none of the rooms, or in one whose
        // members did not load, with which devices were verified or blocked.
        additionalUsers: known && !anew
            ? additionalUsers
            : {...?additionalUsers, ...?members, ...userDeviceKeys.keys},
      ),
      zoneValues: {_readingRooms: true},
    );
    // The SDK does not say whether that worked. Our own list tells.
    if (anew && members != null && userDeviceKeys[userID]?.outdated == false) {
      _lookedUpAfter = drops;
    }
  }

  static final _readingRooms = Object();

  /// A copy where the SDK goes through them with a request for each. A sync
  /// may add some meanwhile.
  @override
  List<Room> get rooms =>
      Zone.current[_readingRooms] == true ? [...super.rooms] : super.rooms;

  /// Files go up before the message that names them.
  @override
  Future<Uri> uploadContent(
    Uint8List file, {
    String? filename,
    String? contentType,
  }) async {
    if (uploadsInTheClear()) {
      throw _mayTryAgain ? const RoomNotKnownYet() : PlainSendRefused();
    }
    return super.uploadContent(
      file,
      filename: filename,
      contentType: contentType,
    );
  }

  /// Written whole, from what is known of the room.
  static const _writtenWhole = {
    EventTypes.RoomPowerLevels,
    EventTypes.RoomPinnedEvents,
    // A room's emoji and stickers.
    'im.ponies.room_emotes',
  };

  /// Not what would replace something not known yet: nobody would have a role
  /// any more.
  @override
  Future<String> setRoomStateWithKey(
    String roomId,
    String eventType,
    String stateKey,
    Map<String, Object?> body,
  ) async {
    if (!knowsRooms(this) && _writtenWhole.contains(eventType)) {
      throw const RoomNotKnownYet();
    }
    return super.setRoomStateWithKey(roomId, eventType, stateKey, body);
  }

  /// Every message goes through here, whoever sends it.
  @override
  Future<String> sendMessage(
    String roomId,
    String eventType,
    String txnId,
    Map<String, Object?> body,
  ) async {
    if (!_wouldBePlain(roomId, eventType, body)) {
      return super.sendMessage(roomId, eventType, txnId, body);
    }
    // The SDK leaves it in the clear if it no longer finds the room.
    if (await bringBack(roomId) || _mayTryAgain) throw const RoomNotKnownYet();
    if (!mayGoInTheClear(roomId)) throw PlainSendRefused();
    return super.sendMessage(roomId, eventType, txnId, withoutQuote(body));
  }

  /// Says no more than that a call is over, and the caller would ring on
  /// without it.
  static const _endsCall = {
    EventTypes.CallReject,
    EventTypes.CallHangup,
    ...kRtcDeclineEventTypes,
  };

  bool _wouldBePlain(String roomId, String type, Map<String, Object?> body) {
    if (type == EventTypes.Encrypted || _endsCall.contains(type)) return false;
    // Missing while a sign-in is under way, when an old send may still try.
    if (!(getRoomById(roomId)?.mayBeEncrypted ?? true)) return false;
    // The SDK never encrypts what is only a relation, such as a reaction.
    final onlyRelation = body.length == 1 && body.containsKey('m.relates_to');
    return !(encryptionEnabled && onlyRelation);
  }

  /// Whether a send that is refused may go through once the rooms are known.
  /// Not after another session, which it may be from.
  bool get _mayTryAgain => !knowsRooms(this) && isLogged() && !_signedOut;

  bool _signedOut = false;

  /// Whether [clear] is running.
  bool _clearing = false;

  /// How often [clearCache] ran, and how often it had when everybody's devices
  /// were last looked up with the rooms there.
  int _drops = 0;
  int _lookedUpAfter = 0;

  /// The rooms [clearCache] dropped, and how each was encrypted, if it was.
  final _dropped = <String, Map<String, Object?>?>{};

  /// The same rooms, for what is shown until they are back.
  final _asTheyWere = <String, Room>{};

  /// What is not sent yet, or could not be. It is nowhere but in the store,
  /// which [clearCache] empties.
  Future<List<Event>> _unsent() async {
    final unsent = <Event>[];
    _unsentFiles.clear();
    _sentMeanwhile = {};
    _failedMeanwhile.clear();
    _startedMeanwhile.clear();
    try {
      for (final room in _asTheyWere.values.toList()) {
        unsent.addAll(await database.getEventList(room, onlySending: true));
      }
      for (final event in unsent) {
        await _readFiles(event.transactionId ?? event.eventId);
      }
    } catch (error) {
      debugPrint('Could not read what is not sent: $error');
    }
    return unsent;
  }

  final _unsentFiles = <Uri, Uint8List>{};

  /// The transaction ids of what was sent or taken back since [_unsent] looked.
  Set<String>? _sentMeanwhile;

  /// The same for what could not be sent.
  final _failedMeanwhile = <String>{};

  /// What was first sent since then, with its room.
  final _startedMeanwhile = <String, (String, MatrixEvent)>{};

  /// Done once the files of those are in [_unsentFiles].
  Future<void> _readingFiles = Future.value();

  /// Where the SDK keeps a file, to send it again.
  static List<Uri> _filesOf(String txnId) => [
    for (final kind in ['file', 'thumbnail'])
      Uri(scheme: 'cache', host: kind, path: txnId),
  ];

  Future<void> _readFiles(String txnId) async {
    for (final file in _filesOf(txnId)) {
      try {
        if (await database.getFile(file) case final bytes?) {
          _unsentFiles[file] = bytes;
        }
      } catch (error) {
        debugPrint('Could not read a file that is not sent: $error');
      }
    }
  }

  void _noteSent(SyncUpdate sync) {
    final sent = _sentMeanwhile;
    if (sent == null) return;
    for (final MapEntry(key: roomId, value: room) in {
      ...?sync.rooms?.join,
    }.entries) {
      for (final event in room.timeline?.events ?? const <MatrixEvent>[]) {
        final status = event.unsigned?[messageSendingStatusKey];
        final id = event.unsigned?['transaction_id'] ?? event.eventId;
        if (status is! int || id is! String) continue;
        final now = eventStatusFromInt(status);
        if (now.isSent) sent.add(id);
        now.isError ? _failedMeanwhile.add(id) : _failedMeanwhile.remove(id);
        if (now.isSending && !_startedMeanwhile.containsKey(id)) {
          final before = _readingFiles;
          final files = _readFiles(id);
          _readingFiles = before.then((_) => files);
        }
        if (now.isSending) {
          // A copy: the SDK goes on with the same one.
          final copy = MatrixEvent.fromJson(event.toJson())
            ..unsigned = {...?event.unsigned};
          _startedMeanwhile[id] = (roomId, copy);
        }
      }
    }
  }

  Future<void> _storeUnsent(List<Event> unsent) async {
    try {
      // Before the first sync, which opens the chats again. The files may take
      // longer.
      await database.transaction(() async {
        final events = {
          // The newest comes first, and is to be stored last.
          for (final event in unsent.reversed)
            event.eventId: (
              event.room.id,
              MatrixEvent(
                type: event.type,
                content: event.content,
                senderId: event.senderId,
                eventId: event.eventId,
                roomId: event.room.id,
                originServerTs: event.originServerTs,
                stateKey: event.stateKey,
                unsigned: {
                  ...?event.unsigned,
                  messageSendingStatusKey: event.status.intValue,
                },
              ),
            ),
          ..._startedMeanwhile,
        };
        for (final MapEntry(key: id, value: (roomId, event))
            in events.entries) {
          if (_sentMeanwhile?.contains(id) ?? false) continue;
          if (_failedMeanwhile.contains(id)) {
            event.unsigned = {
              ...?event.unsigned,
              messageSendingStatusKey: EventStatus.error.intValue,
            };
          }
          await database.storeEventUpdate(
            roomId,
            event,
            EventUpdateType.timeline,
            this,
          );
        }
      });
      await _readingFiles;
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final MapEntry(key: file, value: bytes) in _unsentFiles.entries) {
        if (_sentMeanwhile?.contains(file.pathSegments.last) ?? false) continue;
        await database.storeFile(file, bytes, now);
      }
    } catch (error) {
      debugPrint('Could not store what is not sent: $error');
    } finally {
      _unsentFiles.clear();
      _failedMeanwhile.clear();
      _startedMeanwhile.clear();
      _sentMeanwhile = null;
    }
  }

  /// Whether [clearCache] dropped the rooms and they are not back yet.
  bool get isLoadingAnew => _dropped.isNotEmpty && !knowsRooms(this);

  /// The same, until [onLoadedAnew]: what the first sync brought may not be
  /// stored yet.
  bool get isReplacingRooms => isLoadingAnew || _storingRooms;

  bool _storingRooms = false;

  /// Has the first sync replace what is stored of a room that was brought back,
  /// which is no more than what was sent since. The SDK would put everything
  /// else before it.
  @override
  Future<SyncUpdate> sync({
    String? filter,
    String? since,
    bool? fullState,
    PresenceType? setPresence,
    int? timeout,
    bool? useStateAfter,
  }) async {
    final update = await super.sync(
      filter: filter,
      since: since,
      fullState: fullState,
      setPresence: setPresence,
      timeout: timeout,
      useStateAfter: useStateAfter,
    );
    if (since != null) return update;
    for (final MapEntry(key: id, value: room) in {
      ...?update.rooms?.join,
    }.entries) {
      if (!_isMissing(id)) room.timeline?.limited = true;
    }
    return update;
  }

  /// Not a page asked for before the rooms were dropped. It would be stored
  /// next to what the first sync brings, with a gap that nobody sees.
  @override
  Future<GetRoomEventsResponse> getRoomEvents(
    String roomId,
    Direction dir, {
    String? from,
    String? to,
    int? limit,
    String? filter,
  }) async {
    final drops = _drops;
    final page = await super.getRoomEvents(
      roomId,
      dir,
      from: from,
      to: to,
      limit: limit,
      filter: filter,
    );
    if (drops != _drops) throw const RoomNotKnownYet();
    return page;
  }

  /// What was on its way in them.
  final _waiting = <String, List<Completer<dynamic>>>{};

  /// What is on its way in [from] also is in [to]. Otherwise the SDK takes what
  /// is older than a minute for failed.
  static List<String> _keepQueued(Room from, Room to) {
    final ids = [...from.sendingQueueEventsByTxId];
    to.sendingQueueEventsByTxId.addAll(
      ids.where((id) => !to.sendingQueueEventsByTxId.contains(id)),
    );
    return ids;
  }

  /// Has a new message wait for those before it. The SDK keeps them with the
  /// room it dropped.
  void _keepOrder() {
    for (final room in rooms) {
      final before = _asTheyWere[room.id];
      if (before == null || identical(before, room)) continue;
      final ids = _keepQueued(before, room);
      for (final sending in {
        ...?_waiting.remove(room.id),
        // A file joins them only when it is uploaded.
        ...before.sendingQueue,
      }) {
        if (sending.isCompleted || room.sendingQueue.contains(sending)) {
          continue;
        }
        room.sendingQueue.add(sending);
        unawaited(
          sending.future.whenComplete(() {
            room.sendingQueue.remove(sending);
            room.sendingQueueEventsByTxId.removeWhere(
              (id) =>
                  ids.contains(id) &&
                  !before.sendingQueueEventsByTxId.contains(id),
            );
          }),
        );
      }
    }
  }

  /// Counts the sessions that ended.
  int _ended = 0;

  /// Written whole, from what the last sync told: whoever was ignored since
  /// would not be any more.
  Future<void> _readIgnored() async {
    const type = 'm.ignored_user_list';
    try {
      final content = await getAccountData(userID!, type);
      accountData[type] = BasicEvent(type: type, content: content);
    } on MatrixException catch (error) {
      if (error.error != MatrixError.M_NOT_FOUND) rethrow;
    }
  }

  @override
  Future<void> ignoreUser(String userId, {bool leaveRooms = true}) async {
    await _readIgnored();
    await super.ignoreUser(userId, leaveRooms: leaveRooms);
  }

  @override
  Future<void> unignoreUser(String userId) async {
    await _readIgnored();
    await super.unignoreUser(userId);
  }

  /// Drops all rooms and loads everything anew, as ignoring somebody does.
  @override
  Future<void> clearCache() async {
    final before = _dropping;
    final done = Completer<void>();
    _dropping = done.future;
    // What the one before puts back would be lost.
    await before;
    try {
      await _clearCache();
    } finally {
      done.complete();
    }
  }

  /// Done once the newest [clearCache] is.
  Future<void> _dropping = Future.value();

  Future<void> _clearCache() async {
    if (_clearing || !isLogged()) return;
    final ended = _ended;
    // A sync that is still being read may tell of an encryption.
    await abortSync();
    if (ended != _ended) return;
    // The next sync does not name whose devices changed until then.
    for (final list in userDeviceKeys.values) {
      list.outdated = true;
    }
    try {
      // Stored first: the app may end before that sync.
      await database.transaction(() async {
        for (final id in userDeviceKeys.keys.toList()) {
          await database.storeUserDeviceKeysInfo(id, true);
        }
      });
    } catch (error) {
      // Going on is what starts the sync again.
      debugPrint('Could not store whose devices to look up: $error');
    }
    if (ended != _ended) return;
    // Some of an earlier time may have been left since.
    if (knowsRooms(this)) {
      _dropped.clear();
      _asTheyWere.clear();
    }
    for (final room in rooms) {
      final first = _asTheyWere.putIfAbsent(room.id, () => room);
      if (!identical(first, room)) _keepQueued(room, first);
      // An invite would come back as a room that was joined.
      if (room.membership != Membership.join) continue;
      final encryption = room.getState(EventTypes.Encryption)?.content;
      _dropped[room.id] = room.encrypted ? encryption : _dropped[room.id];
    }
    _drops++;
    // What is on its way now is of this session.
    _signedOut = false;
    final unsent = await _unsent();
    if (ended != _ended) return;
    for (final room in rooms) {
      _waiting[room.id] = [...room.sendingQueue];
    }
    // Nothing is encrypted for the devices known from before, also until the
    // lookup starts.
    final lookup = Completer<void>();
    firstSyncReceived = lookup.future..ignore();
    try {
      try {
        await super.clearCache();
      } catch (error) {
        // The rooms are gone all the same, and only a sync brings them back.
        debugPrint('Could not empty the store: $error');
        if (ended != _ended) return;
        encryption?.keyManager.clearOutboundGroupSessions();
        onCacheCleared.add(true);
        backgroundSync = true;
      }
      if (ended == _ended) await _storeUnsent(unsent);
      if (ended == _ended) unawaited(_lookUpAnew());
    } finally {
      final started = firstSyncReceived;
      if (encryption == null) {
        lookup.complete();
      } else if (identical(started, lookup.future)) {
        lookup.completeError(const RoomNotKnownYet());
      } else {
        lookup.complete(started);
      }
    }
  }

  /// Looks up everybody's devices until that worked: nothing is encrypted for
  /// those known from before.
  Future<void> _lookUpAnew() async {
    final (ended, drops) = (_ended, _drops);
    bool isOver() => _closed || ended != _ended || drops != _drops;
    while (!isOver() && encryption != null) {
      final lookup = _lookUpOnce();
      // Waited for before a new session to encrypt with is made: a message may
      // go out before the first sync. It tries again if this fails.
      firstSyncReceived = lookup;
      try {
        return await lookup;
      } catch (error) {
        debugPrint('Could not look up devices: $error');
      }
      await Future<void>.delayed(const Duration(seconds: 5));
    }
  }

  Future<void> _lookUpOnce() async {
    await userDeviceKeysLoading;
    await updateUserDeviceKeys();
    // The SDK does not say whether that worked. Our own list tells.
    if (userDeviceKeys[userID]?.outdated != false) {
      throw const RoomNotKnownYet();
    }
  }

  bool _isMissing(String roomId) => !rooms.any((room) => room.id == roomId);

  /// Adds the room if [clearCache] dropped it, encrypted if it was.
  Future<bool> bringBack(String roomId) async {
    if (knowsRooms(this) ||
        !_isMissing(roomId) ||
        !_dropped.containsKey(roomId)) {
      return false;
    }
    await database.transaction(
      () => handleSync(
        SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(join: {roomId: JoinedRoomUpdate()}),
        ),
      ),
    );
    return true;
  }

  /// What the SDK adds itself, such as a message on its way. It would add a
  /// room that is missing with nothing known of it.
  @override
  Future<void> handleSync(SyncUpdate sync, {Direction? direction}) async {
    _noteSent(sync);
    // A new message is shown before it waits for others.
    if (isLoadingAnew) _keepOrder();
    final join = sync.rooms?.join;
    if (sync.nextBatch.isNotEmpty ||
        join == null ||
        !join.keys.any(_isMissing)) {
      return super.handleSync(sync, direction: direction);
    }
    // A copy: the SDK uses the same one again.
    await super.handleSync(
      SyncUpdate(
        nextBatch: '',
        accountData: sync.accountData,
        toDevice: sync.toDevice,
        rooms: RoomsUpdate(
          join: {
            for (final MapEntry(key: id, value: update) in join.entries)
              if (!_isMissing(id))
                id: update
              // Otherwise it was left, or is one of another account.
              else if (!knowsRooms(this) && _dropped.containsKey(id))
                id: _bringingBack(id, update),
          },
          invite: sync.rooms?.invite,
          leave: sync.rooms?.leave,
        ),
      ),
      direction: direction,
    );
    _keepOrder();
  }

  JoinedRoomUpdate _bringingBack(String roomId, JoinedRoomUpdate update) {
    final encryption = _dropped[roomId];
    if (encryption == null) return update;
    return JoinedRoomUpdate(
      summary: update.summary,
      state: [
        ...?update.state,
        MatrixEvent(
          type: EventTypes.Encryption,
          content: encryption,
          senderId: userID!,
          stateKey: '',
          eventId: generateUniqueTransactionId(),
          originServerTs: DateTime(1970),
        ),
      ],
      timeline: update.timeline,
      ephemeral: update.ephemeral,
      accountData: update.accountData,
      unreadNotifications: update.unreadNotifications,
    );
  }

  /// Takes out what was brought back, maybe before the app was started again,
  /// but was left meanwhile. The first sync does not name such a room.
  void _checkBroughtBack(SyncUpdate sync) {
    if (sync.nextBatch.isEmpty || knowsRooms(this)) return;
    final loadedAnew = isLoadingAnew;
    // What is not there now was left. Some of it is stored again.
    final left = {
      ...{for (final room in rooms) room.id},
      ..._asTheyWere.keys,
    }.difference({...?sync.rooms?.join?.keys, ...?sync.rooms?.invite?.keys});
    _dropped.clear();
    _keepOrder();
    _asTheyWere.clear();
    _waiting.clear();
    for (final id in left) {
      rooms.removeWhere((room) => room.id == id);
      unawaited(
        // As a whole, and before the next sync, which may bring it again.
        database
            .transaction(() => database.forgetRoom(id))
            .catchError(
              (Object error) => debugPrint('Could not forget $id: $error'),
            ),
      );
    }
    // The SDK leaves a room it has as it is.
    for (final MapEntry(key: id, value: invite) in {
      ...?sync.rooms?.invite,
    }.entries) {
      final room = getRoomById(id);
      if (room == null || room.membership != Membership.join) continue;
      room.membership = Membership.invite;
      unawaited(
        database
            .transaction(() async {
              await database.forgetRoom(id);
              await database.storeRoomUpdate(id, invite, null, this);
              for (final state in invite.inviteState ?? const []) {
                await database.storeEventUpdate(
                  id,
                  state,
                  EventUpdateType.inviteState,
                  this,
                );
              }
            })
            .catchError(
              (Object error) => debugPrint('Could not store $id: $error'),
            ),
      );
    }
    if (loadedAnew) {
      _storingRooms = true;
      unawaited(_sayLoadedAnew());
    }
  }

  /// Once the sync is stored. What reads the store before would remember what
  /// is not in it yet as missing.
  Future<void> _sayLoadedAnew() async {
    try {
      await database.transaction(() async {});
    } catch (_) {
      // Closed, and nobody is there to tell.
    }
    _storingRooms = false;
    if (!_loadedAnew.isClosed) _loadedAnew.add(null);
  }

  final _loadedAnew = StreamController<void>.broadcast();

  /// Fires when the rooms [clearCache] dropped are there again, as new objects.
  Stream<void> get onLoadedAnew => _loadedAnew.stream;

  @override
  Future<void> clear() async {
    _signedOut = _clearing = true;
    _ended++;
    _dropped.clear();
    _asTheyWere.clear();
    _waiting.clear();
    _unsentFiles.clear();
    _sentMeanwhile = null;
    try {
      // Ends the encryption as well.
      await super.clear();
    } finally {
      _clearing = false;
      _late = null;
      _publishLater = false;
      _devicesReloaded = false;
      _unread.clear();
      _changed.clear();
    }
  }

  @override
  Future<void> dispose({bool closeDatabase = true}) async {
    _closed = true;
    for (final listening in _listening) {
      unawaited(listening.cancel());
    }
    // An account that is being published still has to be stored.
    try {
      await _storing?.timeout(const Duration(seconds: 10));
    } catch (error) {
      debugPrint('The encryption was still starting: $error');
    }
    try {
      await super.dispose(closeDatabase: closeDatabase);
    } finally {
      _late = null;
    }
  }
}

/// The rooms, as they were while they are loaded anew. Not to send in.
Iterable<Room> roomsToShow(Client client) =>
    client is HardlineClient && client.isLoadingAnew
    ? client._asTheyWere.values
    : client.rooms;

/// One of [roomsToShow].
Room? roomToShow(Client client, String roomId) =>
    (client is HardlineClient && client.isLoadingAnew
        ? client._asTheyWere[roomId]
        : null) ??
    client.getRoomById(roomId);
