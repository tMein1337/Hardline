// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';
import 'package:pointycastle/export.dart'
    show AEADParameters, AESEngine, GCMBlockCipher, KeyParameter;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/providers/login_state_provider.dart';
import '../activity/activity_prefs_controller.dart';
import '../people/own_status.dart';
import '../settings/sync/sync_items.dart';
import '../settings/sync/sync_store.dart';
import '../shell/floating/pinned_dms.dart';
import '../shell/floating/space_order.dart';
import '../voice/voice_prefs_controller.dart';
import 'account_registry.dart';

/// The preference keys that belong to one account, as `<prefix>:<user id>`.
const kPerAccountPrefixes = [
  'activity_prefs_v1',
  'dock_chats_v1',
  'own_status_v1',
  'pinned_dms_v1',
  'pinned_dms_top_v1',
  'quiet_hours_claim_v1',
  'space_order_v1',
  'voice_prefs_v1',
];

/// An account's settings, kept encrypted after it signed out.
const _keptPrefix = 'kept_account_v1';

/// Where the key to [_keptPrefix] lives: in the account's own data on its
/// homeserver, not on this computer.
const kKeptSettingsType = 'org.hardline.kept_settings';

String _keptKey(String userId) => '$_keptPrefix:$userId';

/// The per-account keys [prefs] holds for [userId].
List<String> accountSettingKeys(SharedPreferences prefs, String userId) => [
  for (final prefix in kPerAccountPrefixes)
    if (prefs.containsKey('$prefix:$userId')) '$prefix:$userId',
];

/// Removes [userId]'s settings from [prefs], plain and kept.
Future<void> deleteAccountSettings(
  SharedPreferences prefs,
  String userId,
) async {
  await forgetSync(prefs, userId);
  for (final key in [...accountSettingKeys(prefs, userId), _keptKey(userId)]) {
    await prefs.remove(key);
  }
}

/// What a signed-out account left in the preference store.
@immutable
class Leftover {
  const Leftover(this.userId, {required this.encrypted});

  final String userId;

  /// Kept on purpose, encrypted; otherwise plain settings from before
  /// signing out deleted them.
  final bool encrypted;
}

/// Accounts that are not signed in here but left settings behind.
List<Leftover> leftovers(SharedPreferences prefs, Set<String> signedIn) {
  final found = <String, bool>{};
  for (final key in prefs.getKeys()) {
    final colon = key.indexOf(':');
    if (colon < 0) continue;
    final prefix = key.substring(0, colon);
    final userId = key.substring(colon + 1);
    if (signedIn.contains(userId)) continue;
    if (prefix == _keptPrefix) {
      found[userId] = true;
    } else if (kPerAccountPrefixes.contains(prefix)) {
      found.putIfAbsent(userId, () => false);
    }
  }
  return [
    for (final MapEntry(:key, :value) in found.entries)
      Leftover(key, encrypted: value),
  ]..sort((a, b) => a.userId.compareTo(b.userId));
}

/// Encrypts [userId]'s settings in [prefs] under a new random key, and hands
/// the key to the homeserver as account data. The plain values stay until
/// [clearAccountSettings].
///
/// Whoever finds the preference file has only ciphertext; the key comes back
/// only by signing in to that account. Throws if the homeserver did not take
/// the key, and leaves everything as it was then.
Future<void> sealAccountSettings(
  SharedPreferences prefs,
  Client client,
  String userId,
) async {
  final keys = accountSettingKeys(prefs, userId);
  if (keys.isEmpty) return;
  final plain = <String, Object?>{
    for (final key in keys) key.substring(0, key.indexOf(':')): prefs.get(key),
  };
  final secret = _random(32);
  final sealed = sealBytes(secret, utf8.encode(jsonEncode(plain)));
  await client.setAccountData(userId, kKeptSettingsType, {
    'v': 1,
    'key': base64Encode(secret),
  });
  if (!await prefs.setString(_keptKey(userId), base64Encode(sealed))) {
    throw StateError('Could not store the encrypted settings.');
  }
}

/// Removes the plain values that [sealAccountSettings] encrypted.
Future<void> clearAccountSettings(
  SharedPreferences prefs,
  String userId,
) async {
  // Before they go: their absence would look like a change to sync.
  await forgetSync(prefs, userId);
  for (final key in accountSettingKeys(prefs, userId)) {
    await prefs.remove(key);
  }
}

/// [sealAccountSettings] and [clearAccountSettings] in one.
@visibleForTesting
Future<void> keepAccountSettings(
  SharedPreferences prefs,
  Client client,
  String userId,
) async {
  await sealAccountSettings(prefs, client, userId);
  await clearAccountSettings(prefs, userId);
}

/// Puts [userId]'s kept settings back, if there are any and the homeserver
/// still has their key. True if something was restored.
Future<bool> restoreAccountSettings(
  SharedPreferences prefs,
  Client client,
  String userId,
) async {
  final stored = prefs.getString(_keptKey(userId));
  if (stored == null) return false;
  Map<String, Object?> data;
  try {
    data = await client.getAccountData(userId, kKeptSettingsType);
  } on MatrixException catch (error) {
    if (error.error != MatrixError.M_NOT_FOUND) rethrow;
    data = const {};
  }
  final key = data['key'];
  if (key is! String) {
    // The key is gone: what is here can never be read again.
    await prefs.remove(_keptKey(userId));
    return false;
  }
  final plain =
      jsonDecode(
            utf8.decode(openBytes(base64Decode(key), base64Decode(stored))),
          )
          as Map<String, Object?>;
  // What is synced by now is newer than what was kept, and the kept values
  // would be taken for a change made just now. All of this in one go, so that
  // no comparison sees half of it.
  final sync = StoredSync.read(prefs, userId);
  final synced = {
    if (sync != null && sync.on)
      for (final group in sync.known.keys)
        group: readSyncItems(prefs, group, userId),
  };
  for (final MapEntry(key: prefix, :value) in plain.entries) {
    if (!kPerAccountPrefixes.contains(prefix)) continue;
    writePref(prefs, '$prefix:$userId', value);
  }
  for (final MapEntry(key: group, value: items) in synced.entries) {
    final now = readSyncItems(prefs, group, userId, alsoEntries: items.keys);
    writeSyncItems(prefs, {
      for (final id in now.keys)
        if (fingerprint(now[id]) != fingerprint(items[id])) id: items[id],
    }, userId);
  }
  // Only once all of it is on the disk: there is no other copy.
  final done = await Future.wait([
    for (final key in accountSettingKeys(prefs, userId))
      writePref(prefs, key, prefs.get(key)),
  ]);
  if (done.contains(false)) {
    throw StateError('Could not store the settings kept for the account');
  }
  await prefs.remove(_keptKey(userId));
  // Used up: the next sign-out makes a new one if asked to.
  await client.setAccountData(userId, kKeptSettingsType, {});
  return true;
}

Uint8List _random(int length) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

const _nonceLength = 12;

/// AES-256-GCM; the nonce goes in front.
Uint8List sealBytes(Uint8List key, List<int> plain) {
  final nonce = _random(_nonceLength);
  final cipher = GCMBlockCipher(AESEngine())
    ..init(true, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));
  return Uint8List.fromList([
    ...nonce,
    ...cipher.process(Uint8List.fromList(plain)),
  ]);
}

/// Opens what [sealBytes] made; throws if it was changed or [key] is another.
Uint8List openBytes(Uint8List key, Uint8List sealed) {
  final cipher = GCMBlockCipher(AESEngine())
    ..init(
      false,
      AEADParameters(
        KeyParameter(key),
        128,
        sealed.sublist(0, _nonceLength),
        Uint8List(0),
      ),
    );
  return cipher.process(sealed.sublist(_nonceLength));
}

/// Kept alive by `BackgroundWorkers`: once an account is signed in, puts back
/// what it kept when it signed out.
final keptSettingsRestorerProvider = Provider<void>((ref) {
  final login = ref.watch(loginStateProvider).value;
  if (login != LoginState.loggedIn) return;
  final client = ref.watch(clientProvider);
  final userId = client.userID;
  if (userId == null) return;
  final prefs = ref.read(prefsProvider);
  if (!prefs.containsKey(_keptKey(userId))) return;
  Future<void> run() async {
    try {
      if (!await restoreAccountSettings(prefs, client, userId)) return;
      if (!ref.mounted) return;
      ref
        ..invalidate(activityPrefsProvider)
        ..invalidate(ownStatusProvider)
        ..invalidate(pinnedDmsProvider)
        ..invalidate(pinnedTopDmsProvider)
        ..invalidate(spaceOrderProvider)
        ..invalidate(dockedChatsProvider)
        ..invalidate(voicePrefsProvider);
    } catch (error) {
      debugPrint('Could not restore the kept settings of $userId: $error');
    }
  }

  unawaited(run());
});

/// What signed-out accounts left here, for Settings › Security.
final leftoversProvider = Provider<List<Leftover>>((ref) {
  final signedIn = {
    for (final entry in ref.watch(accountRegistryProvider).entries)
      entry.userId,
  };
  return leftovers(ref.watch(prefsProvider), signedIn);
});
