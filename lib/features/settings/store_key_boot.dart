// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../bootstrap/matrix_bootstrap.dart';
import '../../core/storage/store_cipher.dart';
import '../../core/storage/system_key.dart';
import '../accounts/account_registry.dart';

// What `main()` settles about the store key before there is a client: whether
// the system's key opens the stores, and moving plain stores over to it. See
// `core/storage/system_key.dart` for why there is such a key at all.

/// The key store for this installation, or null where the platform has none.
Future<SystemKeyStore?> deviceKeyStore() async =>
    systemKeyStoreFor(await storageRootPath());

/// The key in [store], or null if there is none or it cannot be read.
Future<String?> readSystemKey(SystemKeyStore? store) async {
  if (store == null) return null;
  try {
    return await store.read();
  } catch (error) {
    debugPrint('Could not read the system key: $error');
    return null;
  }
}

/// Whether the store at [path] opens with [key].
Future<bool> storeOpensWith(String path, String key) async {
  sqfliteFfiInit();
  try {
    final database = await openStore(path: path, passphrase: key);
    await database.close();
    return true;
  } on WrongStorePassphrase {
    return false;
  } on StoreCipherUnavailable {
    return false;
  }
}

/// The storage keys of replaced sessions (`readReplacedSessions`) whose store
/// opens with [key], or without one when it is null. A damaged one is left
/// out: no other store has to wait for it.
Future<List<String>> replacedStores(
  SharedPreferences prefs,
  String? key,
) async {
  final open = <String>[];
  for (final storageKey in readReplacedSessions(prefs).keys) {
    try {
      final path = await accountStorePath(storageKey);
      if (!await File(path).exists()) continue;
      sqfliteFfiInit();
      final database = await openStore(path: path, passphrase: key);
      await database.close();
      open.add(storageKey);
    } catch (error) {
      debugPrint('Leaving out the replaced store $storageKey: $error');
    }
  }
  return open;
}

/// Encrypts every plain store among [paths] with [key]. Files that do not
/// exist yet are skipped; they are created encrypted.
///
/// All or none: if one fails, the ones already moved go back to plain and
/// the result is false, so the stores never disagree about their key.
Future<bool> encryptPlainStores(Iterable<String> paths, String key) async {
  sqfliteFfiInit();
  try {
    await requireCipherSupport();
  } on StoreCipherUnavailable {
    return false;
  }
  final moved = <String>[];
  try {
    for (final path in paths) {
      if (!await File(path).exists()) continue;
      if (await storeIsEncrypted(path)) continue;
      await rekeyStoreAt(path: path, from: null, to: key);
      moved.add(path);
    }
    return true;
  } catch (error, stack) {
    debugPrint(
      'Encrypting the stores with the system key failed: $error\n$stack',
    );
    for (final path in moved) {
      try {
        await rekeyStoreAt(path: path, from: key, to: null);
      } catch (error) {
        debugPrint('Could not put $path back: $error');
      }
    }
    return false;
  }
}
