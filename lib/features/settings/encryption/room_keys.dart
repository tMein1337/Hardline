// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Moving this account's room keys out to a file and back in.
///
/// A room key (a Megolm session) is what decrypts the messages one sender sent
/// in one room over a stretch of time. The key backup on the homeserver is the
/// usual way they reach a new session; a file is the way that needs nothing
/// but the two clients — for a server without backup, a backup somebody
/// deleted, or moving history between Element and Hardline by hand.
///
/// [room_key_file.dart] is the encryption of the file; this is what goes in it
/// and how it gets into and out of the SDK.
library;

import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:matrix/encryption/key_manager.dart';
import 'package:matrix/encryption/utils/session_key.dart';
import 'package:matrix/encryption/utils/stored_inbound_group_session.dart';
import 'package:matrix/matrix.dart';

import 'room_key_file.dart';
import '../../../l10n/l10n.dart';

/// One room key as it appears in an export: the fields Element writes and
/// reads, nothing of this app's own.
class ExportedRoomKey {
  const ExportedRoomKey({
    required this.roomId,
    required this.sessionId,
    required this.senderKey,
    required this.sessionKey,
    this.senderClaimedKeys = const {},
    this.forwardingChain = const [],
  });

  final String roomId;
  final String sessionId;

  /// Curve25519 key of the device that created the session.
  final String senderKey;

  /// The session itself, in Megolm's export format from its first known
  /// index.
  final String sessionKey;

  /// Usually just `ed25519` — the signing key the creator claimed.
  final Map<String, String> senderClaimedKeys;

  /// The devices the key passed through before it reached us.
  final List<String> forwardingChain;

  Map<String, Object?> toJson() => {
    'algorithm': AlgorithmTypes.megolmV1AesSha2,
    'room_id': roomId,
    'sender_key': senderKey,
    'session_id': sessionId,
    'session_key': sessionKey,
    'sender_claimed_keys': senderClaimedKeys,
    'forwarding_curve25519_key_chain': forwardingChain,
  };

  /// Null for an entry that cannot be imported: another algorithm, or a
  /// required field missing. Element skips those too rather than refusing the
  /// whole file.
  static ExportedRoomKey? tryParse(Object? json) {
    if (json is! Map) return null;
    if (json['algorithm'] != AlgorithmTypes.megolmV1AesSha2) return null;
    final roomId = json['room_id'];
    final sessionId = json['session_id'];
    final senderKey = json['sender_key'];
    final sessionKey = json['session_key'];
    if (roomId is! String ||
        sessionId is! String ||
        senderKey is! String ||
        sessionKey is! String) {
      return null;
    }
    final claimed = json['sender_claimed_keys'];
    final chain = json['forwarding_curve25519_key_chain'];
    return ExportedRoomKey(
      roomId: roomId,
      sessionId: sessionId,
      senderKey: senderKey,
      sessionKey: sessionKey,
      senderClaimedKeys: {
        if (claimed is Map)
          for (final MapEntry(:key, :value) in claimed.entries)
            if (key is String && value is String) key: value,
      },
      forwardingChain: [
        if (chain is List)
          for (final link in chain)
            if (link is String) link,
      ],
    );
  }
}

/// The JSON that goes inside the file.
String encodeRoomKeyList(Iterable<ExportedRoomKey> keys) =>
    jsonEncode([for (final key in keys) key.toJson()]);

/// What came out of a file: the keys that can be imported, and how many
/// entries there were in all.
typedef RoomKeyList = ({List<ExportedRoomKey> keys, int total});

/// Reads the JSON from inside the file. Throws [RoomKeyFileException] when it
/// is not a list at all — after a passphrase that checked out, that means a
/// file from some other program that happens to share the armour.
RoomKeyList decodeRoomKeyList(String json) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    throw RoomKeyFileException(l10n.keyFileHasNo);
  }
  if (decoded is! List) {
    throw RoomKeyFileException(l10n.keyFileHasNo);
  }
  return (
    keys: [for (final entry in decoded) ?ExportedRoomKey.tryParse(entry)],
    total: decoded.length,
  );
}

/// How an import went.
typedef RoomKeyImportResult = ({int imported, int total});

/// Every room key this session holds, encrypted with [passphrase] into the
/// text of a key file.
///
/// Returns the file and how many keys are in it. The keys are read from the
/// SDK's store rather than its memory: the store has every session ever
/// received, memory only the rooms opened since the app started.
Future<({String file, int count})> exportRoomKeys(
  Client client,
  String passphrase,
) async {
  final userId = client.userID;
  if (userId == null || client.encryption == null) {
    throw RoomKeyFileException(l10n.encryptionUnavailableBuild);
  }

  final stored = await client.database.getAllInboundGroupSessions();
  final keys = [for (final entry in stored) ?_exported(entry, userId)];

  final plaintext = encodeRoomKeyList(keys);
  // PBKDF2 is seconds of CPU; off the UI isolate so the window keeps drawing.
  final file = await _encryptOffThread(plaintext, passphrase);
  return (file: file, count: keys.length);
}

/// Null for one that cannot be read.
ExportedRoomKey? _exported(StoredInboundGroupSession entry, String userId) {
  try {
    final session = SessionKey.fromDb(entry, userId);
    final inbound = session.inboundGroupSession;
    if (!session.isValid || inbound == null) return null;
    return ExportedRoomKey(
      roomId: session.roomId,
      sessionId: session.sessionId,
      senderKey: session.senderKey,
      sessionKey: inbound.exportAtFirstKnownIndex(),
      senderClaimedKeys: session.senderClaimedKeys,
      forwardingChain: session.forwardingCurve25519KeyChain,
    );
  } catch (error) {
    // Damaged. It must not hold up the others.
    debugPrint('Skipping an unreadable room key: $error');
    return null;
  }
}

/// Hands the keys that [from] has not backed up to [to], a newer session of
/// the same account, [userId]. False when one did not get there; those that
/// did are not tried again.
Future<bool> moveRoomKeys({
  required DatabaseApi from,
  required Client to,
  required String userId,
}) async {
  while (true) {
    // The SDK hands out 50 at a time.
    final waiting = await from.getInboundGroupSessionsToUpload();
    if (waiting.isEmpty) return true;
    final keyManager = to.encryption?.keyManager;
    if (to.userID != userId || keyManager == null) return false;
    for (final entry in waiting) {
      final key = _exported(entry, userId);
      // One that cannot be read here cannot be read anywhere.
      if (key != null) {
        await _takeIn(keyManager, key);
        // Memory alone would not do.
        if (await to.database.getInboundGroupSession(
              key.roomId,
              key.sessionId,
            ) ==
            null) {
          return false;
        }
      }
      await from.markInboundGroupSessionAsUploaded(
        entry.roomId,
        entry.sessionId,
      );
    }
  }
}

/// Whether the session has [key] now.
Future<bool> _takeIn(KeyManager keyManager, ExportedRoomKey key) async {
  // The SDK keeps the better of two, but only compares with what is loaded.
  await keyManager.loadInboundGroupSession(key.roomId, key.sessionId);
  await keyManager.setInboundGroupSession(
    key.roomId,
    key.sessionId,
    key.senderKey,
    {
      'algorithm': AlgorithmTypes.megolmV1AesSha2,
      'room_id': key.roomId,
      'session_id': key.sessionId,
      'session_key': key.sessionKey,
      'forwarding_curve25519_key_chain': key.forwardingChain,
    },
    // An export holds sessions in export format, the same as a forwarded
    // key — not the signed format of a fresh m.room_key.
    forwarded: true,
    senderClaimedKeys: Map.of(key.senderClaimedKeys),
  );
  // The SDK returns nothing either way; a key it could not read is simply
  // not there afterwards.
  return keyManager.getInboundGroupSession(key.roomId, key.sessionId) != null;
}

/// Opens [file] with [passphrase] and hands every key in it to the SDK.
///
/// A key this session already holds in a better form (from an earlier index)
/// is kept as it is; the SDK makes that choice. Imported keys are marked as
/// not yet backed up, so an enabled key backup picks them up on its next run.
///
/// [onProgress] is called with (done, total) as keys go in. Each one can
/// decrypt a room's last message on the spot, so a large file takes a while.
Future<RoomKeyImportResult> importRoomKeys(
  Client client,
  String file,
  String passphrase, {
  void Function(int done, int total)? onProgress,
}) async {
  final encryption = client.encryption;
  if (client.userID == null || encryption == null) {
    throw RoomKeyFileException(l10n.encryptionUnavailableBuild);
  }

  final json = await _decryptOffThread(file, passphrase);
  final list = decodeRoomKeyList(json);
  final keyManager = encryption.keyManager;

  var imported = 0;
  var done = 0;
  for (final key in list.keys) {
    if (await _takeIn(keyManager, key)) imported++;
    onProgress?.call(++done, list.keys.length);
  }
  return (imported: imported, total: list.total);
}

// Top-level, so the closures sent to the isolate capture two strings and
// nothing else — a closure inside the functions above would share their
// context, client included, and that cannot cross an isolate boundary.
Future<String> _encryptOffThread(String plaintext, String passphrase) =>
    Isolate.run(() => encryptRoomKeyFile(plaintext, passphrase));

Future<String> _decryptOffThread(String file, String passphrase) =>
    Isolate.run(() => decryptRoomKeyFile(file, passphrase));
