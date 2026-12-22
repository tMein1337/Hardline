// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the SDK leaves undone between this session and the key backup on the
/// homeserver: fetching keys once the backup can be opened, and sending the
/// last ones before signing out.
library;

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// How many keys are asked for at the same time.
const _parallelRequests = 10;

/// Whether [event] is a message whose key is missing and can be asked for.
bool isLocked(Event event) =>
    event.type == EventTypes.Encrypted &&
    event.content['can_request_session'] == true;

/// When each key was last asked for, so that opening a room again and again
/// does not ask for keys the backup does not have every time.
final _asked = Expando<Map<(String, String), DateTime>>();
const _askAgainAfter = Duration(minutes: 5);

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
  final wanted = <(String, String), Event>{
    for (final event in locked)
      if (isLocked(event))
        if (event.content.tryGet<String>('session_id') case final session?)
          (event.room.id, session): event,
  };
  if (wanted.isEmpty) return true;
  final client = wanted.values.first.room.client;
  final asked = _asked[client] ??= {};
  final now = DateTime.now();
  wanted.removeWhere((key, _) {
    final last = asked[key];
    return last != null && now.difference(last) < _askAgainAfter;
  });
  if (wanted.isEmpty) return true;

  final keyManager = client.encryption?.keyManager;
  if (keyManager == null || !await keyManager.isCached()) return false;
  try {
    // Every request needs this, and each would fetch it for itself.
    await keyManager.getRoomKeysBackupInfo();
  } on MatrixException catch (error) {
    // The account has no backup (any more).
    if (error.error == MatrixError.M_NOT_FOUND) return true;
    rethrow;
  }
  for (final key in wanted.keys) {
    asked[key] = now;
  }

  /// Whether the backup answered. `KeyManager.request` would hide a failure.
  Future<bool> load((String, String) key) async {
    try {
      await keyManager.loadSingleKey(key.$1, key.$2);
      return true;
    } on MatrixException catch (error) {
      if (error.error == MatrixError.M_NOT_FOUND) return true;
      debugPrint('Could not get a key from the backup: $error');
    } catch (error) {
      debugPrint('Could not get a key from the backup: $error');
    }
    return false;
  }

  final keys = wanted.keys.toList();
  for (var i = 0; i < keys.length; i += _parallelRequests) {
    final batch = keys.sublist(i, min(i + _parallelRequests, keys.length));
    final answered = await Future.wait(batch.map(load));
    if (!answered.contains(false)) continue;
    for (final (n, key) in batch.indexed) {
      if (!answered[n]) asked.remove(key);
    }
    keys.skip(i + batch.length).forEach(asked.remove);
    return false;
  }
  return true;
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
    return true;
  } catch (error) {
    debugPrint('Could not back up the remaining room keys: $error');
    return false;
  }
}
