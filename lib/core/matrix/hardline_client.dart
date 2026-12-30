// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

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

  @override
  Encryption? get encryption => _late ?? super.encryption;

  /// Fires when [startEncryption] has: what is loaded can be decrypted now.
  Stream<void> get onEncryptionStarted => _started.stream;
  final _started = StreamController<void>.broadcast();

  Future<bool>? _starting;

  /// Starts the encryption of a session that was opened without, once the
  /// library is there. False when that did not work.
  Future<bool> startEncryption() =>
      _starting ??= _start().whenComplete(() => _starting = null);

  Future<bool> _start() async {
    if (encryptionEnabled) return true;
    if (!isLogged()) return false;
    final token = accessToken;
    final started = Encryption(client: this);
    try {
      final stored = await database.getClient(clientName);
      final account = stored?['olm_account'] as String?;
      // Makes an account and publishes it when there is none yet. Throws
      // while the library is not there.
      await started.init(account);
      final pickled = started.pickledOlmAccount;
      // Signed out meanwhile.
      if (!isLogged() || accessToken != token || pickled == null) {
        await started.dispose();
        return false;
      }
      if (account == null) await database.updateClientKeys(pickled);
    } catch (error) {
      debugPrint('Could not start the encryption: $error');
      await started.dispose();
      return false;
    }
    _late = started;
    // Whose devices changed meanwhile was noted, but not looked up. Asked for
    // now, so that the next message is encrypted for all of them.
    try {
      await updateUserDeviceKeys().timeout(const Duration(seconds: 10));
    } catch (error) {
      debugPrint('Could not look up devices: $error');
    }
    for (final room in rooms.toList()) {
      final last = room.lastEvent;
      if (last == null || last.type != EventTypes.Encrypted) continue;
      final readable = await started.decryptRoomEvent(last);
      if (identical(room.lastEvent, last)) room.lastEvent = readable;
    }
    _started.add(null);
    return true;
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

  bool _wouldBePlain(String roomId, String type, Map<String, Object?> body) {
    if (type == EventTypes.Encrypted) return false;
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
    }
  }

  @override
  Future<void> dispose({bool closeDatabase = true}) async {
    try {
      await super.dispose(closeDatabase: closeDatabase);
    } finally {
      _late = null;
    }
  }
}
