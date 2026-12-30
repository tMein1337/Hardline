// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../../features/voice/matrix_rtc_membership.dart';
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
  });

  /// Started by [startEncryption]. The SDK keeps its own to itself.
  Encryption? _late;

  /// An account whose keys may be published, although that failed. Another one
  /// for the same device would not be accepted by others. Only for this run, as
  /// the SDK has it after a sign-in.
  String? _halfPublished;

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

  /// The part of [_starting] in which others may already send us room keys.
  Future<bool>? _finishing;

  /// Starts the encryption of a session that was opened without, once the
  /// library is there. False when that did not work: nothing is encrypted or
  /// read then, as before.
  Future<bool> startEncryption() =>
      _starting ??= _start().whenComplete(() => _starting = _finishing = null);

  Future<bool> _start() async {
    if (encryption != null) return encryptionEnabled;
    if (!isLogged()) return false;
    final (user, device) = (userID, deviceID);
    bool gone() =>
        _closed || !isLogged() || userID != user || deviceID != device;
    if (!await _loadMembers(gone)) return false;
    return await (_finishing = _finish(gone));
  }

  /// Loads whom to look up. The SDK does that as well, but forgets the devices
  /// of everybody it could not find, with which ones were blocked. It also
  /// asks for one room after the other, which can take longer than the lookup
  /// may.
  Future<bool> _loadMembers(bool Function() gone) async {
    for (final room in rooms.toList()) {
      if (gone()) return false;
      if (!room.encrypted || room.membership != Membership.join) continue;
      try {
        await room.requestParticipants([
          Membership.join,
          Membership.invite,
        ], true);
      } catch (error) {
        debugPrint('Could not load the members of ${room.id}: $error');
        final status = error is MatrixException
            ? error.response?.statusCode
            : null;
        // Another try gets no other answer to a refusal.
        final refused =
            status != null && status >= 400 && status < 500 && status != 429;
        if (!refused) return false;
      }
    }
    return true;
  }

  Future<bool> _finish(bool Function() gone) async {
    final started = await _loadAccount(gone);
    if (started == null) return false;
    final known = await runZoned(
      _lookUpDevices,
      zoneValues: {_startingKey: started},
    );
    if (!known || gone()) {
      await started.dispose();
      return false;
    }
    _late = started;
    for (final room in rooms.toList()) {
      final last = room.lastEvent;
      if (last == null || last.type != EventTypes.Encrypted) continue;
      final readable = await started.decryptRoomEvent(last);
      if (identical(room.lastEvent, last)) room.lastEvent = readable;
    }
    _started.add(null);
    return true;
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
      await updateUserDeviceKeys().timeout(const Duration(minutes: 1));
    } catch (error) {
      debugPrint('Could not look up devices: $error');
    }
    // The SDK does not say whether a lookup worked. Our own list tells.
    return userDeviceKeys[userID]?.outdated == false;
  }

  /// Held while the encryption is [_finishing]: the server sends the room keys in
  /// it only once.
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
    await _finishing?.catchError((Object _) => false);
    return update;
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
          _halfPublished = null;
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

  /// Makes an account for this device, or takes [_halfPublished], and
  /// publishes its keys.
  Future<String> _publishAccount(Encryption started) async {
    final manager = started.olmManager;
    final (user, device) = (userID!, deviceID!);
    Object? failure;
    try {
      // Publishes a new one by itself.
      await manager.init(olmAccount: _halfPublished, deviceId: device);
      if (_halfPublished != null &&
          !await manager.uploadKeys(
            uploadDeviceKeys: true,
            updateDatabase: false,
          )) {
        failure = StateError('The keys were not accepted');
      }
    } catch (error) {
      failure = error;
    }
    final account = manager.pickledOlmAccount;
    if (account == null) throw failure ?? StateError('No account');
    if (failure != null) {
      _halfPublished = account;
      // The SDK goes by a count, which is off when the server has keys left
      // from an earlier account.
      final published = (await queryKeys({user: []})).deviceKeys?[user];
      if (published?[device]?.keys['ed25519:$device'] !=
          started.fingerprintKey) {
        throw failure;
      }
    }
    return account;
  }

  /// Not without the library. No signature can be checked then, and the SDK
  /// would drop every device it asks about, with what was verified.
  @override
  Future<void> updateUserDeviceKeys({Set<String>? additionalUsers}) async {
    if (encryption == null) return;
    await super.updateUserDeviceKeys(additionalUsers: additionalUsers);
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
    if (!(getRoomById(roomId)?.encrypted ?? false)) return false;
    // The SDK never encrypts what is only a relation, such as a reaction.
    final onlyRelation = body.length == 1 && body.containsKey('m.relates_to');
    return !(encryptionEnabled && onlyRelation);
  }

  @override
  Future<void> clear() async {
    try {
      // Ends the encryption as well.
      await super.clear();
    } finally {
      _late = null;
      _halfPublished = null;
      _devicesReloaded = false;
    }
  }

  @override
  Future<void> dispose({bool closeDatabase = true}) async {
    _closed = true;
    // An account that is being published still has to be stored.
    try {
      await _starting?.timeout(const Duration(seconds: 10));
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
