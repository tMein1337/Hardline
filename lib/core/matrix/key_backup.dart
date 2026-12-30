// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the SDK leaves undone between this session and the key backup on the
/// homeserver: fetching keys once the backup can be opened, and sending the
/// last ones before signing out.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// How many keys are asked for at the same time.
const _parallelRequests = 10;

/// Whether [event] is a message whose key is missing and can be asked for.
bool isLocked(Event event) =>
    event.type == EventTypes.Encrypted &&
    event.content['can_request_session'] == true;

/// Whether nobody has tried to decrypt [event] yet: it came while this app
/// could not. The SDK leaves such a message alone when it reads the store.
bool isUntried(Event event) =>
    event.type == EventTypes.Encrypted &&
    !event.redacted &&
    event.content['can_request_session'] == null &&
    event.content['msgtype'] != MessageTypes.BadEncrypted;

/// [event] decrypted, if it [isUntried].
Future<Event> readableEvent(Event event) async {
  final encryption = event.room.client.encryption;
  if (encryption == null || !isUntried(event)) return event;
  return encryption.decryptRoomEvent(event);
}

/// The requests of one login: signing in again makes a new [KeyManager].
final _requests = Expando<_Requests>();

class _Requests {
  _Requests(this.backupKey);

  /// The key the backup is read with. Another one opens another backup, about
  /// which nothing here says anything.
  final String backupKey;

  /// When the backup last answered for a key, so that opening a room again
  /// and again does not ask every time for keys the backup does not have.
  final answered = <(String, String), DateTime>{};

  /// Shared by everyone who wants the same key.
  final running = <(String, String), Future<bool>>{};

  bool isAnswered((String, String) key) {
    final last = answered[key];
    return last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 5);
  }
}

/// Fetches the keys of the [locked] messages from the key backup, each key
/// once. What arrives is announced by `Room.onSessionKeyReceived`. False when
/// the backup could not be opened or reached, so that asking again can help.
///
/// Asks even when the SDK has asked for the same key before: it does so only
/// once per start, also when this session could not open the backup yet, and
/// not at all before it knows that this session is verified.
Future<bool> requestFromBackup(Iterable<Event> locked) async {
  try {
    return await _requestFromBackup(locked);
  } catch (error) {
    debugPrint('Could not ask the key backup: $error');
    return false;
  }
}

Future<bool> _requestFromBackup(Iterable<Event> locked) async {
  final wanted = <(String, String)>{};
  Client? client;
  for (final event in locked) {
    if (!isLocked(event)) continue;
    if (event.content.tryGet<String>('session_id') case final session?) {
      wanted.add((event.room.id, session));
      client = event.room.client;
    }
  }
  if (client == null) return true;
  final encryption = client.encryption;
  if (encryption == null) return false;
  final keyManager = encryption.keyManager;
  if (!await keyManager.isCached()) return false;
  final backupKey = await encryption.ssss.getCached(EventTypes.MegolmBackup);
  if (backupKey == null) return false;
  final known = _requests[keyManager];
  final requests = known?.backupKey == backupKey
      ? known!
      : _requests[keyManager] = _Requests(backupKey);
  wanted.removeWhere(requests.isAnswered);
  if (wanted.isEmpty) return true;

  try {
    // Every request needs this. Not the SDK's copy: another session can have
    // replaced the backup.
    await keyManager.getRoomKeysBackupInfo(false);
  } on MatrixException catch (error) {
    // The account has no backup (any more).
    if (error.error == MatrixError.M_NOT_FOUND) return true;
    rethrow;
  }

  /// Whether the backup answered. `KeyManager.request` would hide a failure.
  Future<bool> load((String, String) key) async {
    try {
      await keyManager.loadSingleKey(key.$1, key.$2);
      // The SDK drops what it cannot read, e.g. with an old backup's key.
      // Asking again does not help then, but a new key does.
      if (keyManager.getInboundGroupSession(key.$1, key.$2) == null) {
        return true;
      }
    } catch (error) {
      if (error is! MatrixException || error.error != MatrixError.M_NOT_FOUND) {
        debugPrint('Could not get a key from the backup: $error');
        return false;
      }
    } finally {
      unawaited(requests.running.remove(key));
    }
    requests.answered[key] = DateTime.now();
    return true;
  }

  // One key that fails must not hold back the others, but when nothing of a
  // batch gets through, the rest would not either.
  var complete = true;
  final keys = wanted.toList();
  for (var i = 0; i < keys.length; i += _parallelRequests) {
    final answered = await Future.wait([
      for (final key in keys.skip(i).take(_parallelRequests))
        if (!requests.isAnswered(key)) requests.running[key] ??= load(key),
    ]);
    if (answered.contains(false)) {
      complete = false;
      if (!answered.contains(true)) break;
    }
  }
  return complete;
}

/// Sends the keys that are not in the key backup yet, all of them.
///
/// `Client.logout` does this for 50 keys at most and then deletes the rest.
/// Returns false when some could not be sent.
Future<bool> backUpRemainingKeys(Client client) async {
  final keyManager = client.encryption?.keyManager;

  Future<Set<String>> next() async => {
    for (final key in await client.database.getInboundGroupSessionsToUpload())
      key.sessionId,
  };

  try {
    var waiting = await next();
    while (waiting.isNotEmpty) {
      if (keyManager == null) return false;
      // Reports no errors: a batch that is still there was not sent.
      await keyManager.uploadInboundGroupSessions();
      final left = await next();
      if (left.any(waiting.contains)) return false;
      waiting = left;
    }
    // Once the server ended the session, the SDK empties the store.
    return client.isLogged();
  } catch (error) {
    debugPrint('Could not back up the remaining room keys: $error');
    return false;
  }
}
