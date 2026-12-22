// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the SDK leaves undone between this session and the key backup on the
/// homeserver: fetching keys once the backup can be opened, and sending the
/// last ones before signing out.
library;

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// How many keys are asked for at the same time.
const _parallelRequests = 10;

/// Whether [event] is a message whose key is missing and can be asked for.
bool isLocked(Event event) =>
    event.type == EventTypes.Encrypted &&
    event.content['can_request_session'] == true;

/// Fetches the keys of the [locked] messages from the key backup, each key
/// once. What arrives is announced by `Room.onSessionKeyReceived`.
///
/// Asks even when the SDK has asked for the same key before: it does so only
/// once per start, also when this session could not open the backup yet, and
/// not at all before it knows that this session is verified.
Future<void> requestFromBackup(Iterable<Event> locked) async {
  final wanted = <(String, String), Event>{
    for (final event in locked)
      if (isLocked(event))
        if (event.content.tryGet<String>('session_id') case final session?)
          (event.room.id, session): event,
  };
  if (wanted.isEmpty) return;
  final keyManager = wanted.values.first.room.client.encryption?.keyManager;
  if (keyManager == null || !await keyManager.isCached()) return;
  try {
    // Every request needs this, and each would fetch it for itself.
    await keyManager.getRoomKeysBackupInfo();
  } catch (error) {
    debugPrint('Could not reach the key backup: $error');
    return;
  }

  final entries = wanted.entries.toList();
  for (var i = 0; i < entries.length; i += _parallelRequests) {
    await Future.wait([
      for (final MapEntry(key: (_, session), value: event)
          in entries.skip(i).take(_parallelRequests))
        keyManager.request(
          event.room,
          session,
          event.content.tryGet<String>('sender_key'),
          onlineKeyBackupOnly: true,
        ),
    ]);
  }
}

/// Sends the keys that are not in the key backup yet, all of them.
///
/// `Client.logout` does this for 50 keys at most and then deletes the rest.
/// Returns false when some could not be sent.
Future<bool> backUpRemainingKeys(Client client) async {
  final keyManager = client.encryption?.keyManager;
  if (keyManager == null) return true;

  Future<Set<String>> next() async => {
    for (final key in await client.database.getInboundGroupSessionsToUpload())
      key.sessionId,
  };

  try {
    var waiting = await next();
    while (waiting.isNotEmpty) {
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
