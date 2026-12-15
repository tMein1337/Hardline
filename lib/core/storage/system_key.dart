// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// A random key for the account stores, kept by the operating system.
///
/// Without a passphrase the stores used to be plain SQLite files: anyone who
/// could copy one (malware running as the user, a backup, a borrowed disk)
/// had the access token and every end-to-end encryption key in it. Now they
/// are encrypted by default with a random 256-bit key that the system keeps
/// for the signed-in user, so a copied file is useless on its own and nobody
/// has to type anything at start.
///
/// - **Windows:** the key is sealed with DPAPI (`CryptProtectData`) for the
///   current Windows user and kept beside the stores. Only that user, signed
///   in on this machine, can unseal it.
/// - **Linux:** the key lives in the Secret Service (GNOME Keyring, KWallet),
///   which unlocks with the desktop login. Without one running the stores stay
///   as they were.
/// - **macOS:** not used. The app sandbox already keeps other apps out of the
///   container the stores live in, and the Keychain would ask for the login
///   password after every update of an app that is not signed by a registered
///   developer.
///
/// A passphrase, when the user sets one, replaces this key: it is then the
/// only thing that opens the stores.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

import 'secret_service.dart';

/// Where the system keeps the key.
abstract interface class SystemKeyStore {
  /// The stored key, or null if there is none or it cannot be read.
  Future<String?> read();

  /// Stores [key], replacing any earlier one. Throws if it could not.
  Future<void> write(String key);

  /// Removes the key.
  Future<void> delete();
}

/// A fresh key: 32 random bytes as hex, which is also how it is handed to
/// SQLite as a passphrase.
String newSystemKey() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 32; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// The key store for this platform, or null where there is none.
///
/// [storageRoot] is the folder the account stores live in.
SystemKeyStore? systemKeyStoreFor(String storageRoot) {
  if (Platform.isWindows) {
    return DpapiKeyStore(File(p.join(storageRoot, 'device-key.dpapi')));
  }
  if (Platform.isLinux) return SecretServiceKeyStore();
  return null;
}

/// Reads the key, creating and storing one first if there is none. Returns
/// null when the store cannot keep a key, and the key only once it reads
/// back, so nothing is ever encrypted with a key that was not kept.
Future<String?> obtainSystemKey(SystemKeyStore store) async {
  try {
    final existing = await store.read();
    if (existing != null) return existing;
    final key = newSystemKey();
    await store.write(key);
    return await store.read() == key ? key : null;
  } catch (error) {
    debugPrint('The system key store is not usable: $error');
    return null;
  }
}

/// Windows: the key sealed with DPAPI for the current user.
class DpapiKeyStore implements SystemKeyStore {
  DpapiKeyStore(this.file);

  final File file;

  /// Mixed into the seal, so another program running as the same user cannot
  /// simply unseal every DPAPI blob it finds. Not a secret; it only makes the
  /// blob Hardline's.
  static final _entropy = utf8.encode('org.hardline.device-key.v1');

  @override
  Future<String?> read() async {
    if (!await file.exists()) return null;
    final plain = _dpapi(await file.readAsBytes(), seal: false);
    return plain == null ? null : ascii.decode(plain);
  }

  @override
  Future<void> write(String key) async {
    final sealed = _dpapi(ascii.encode(key), seal: true);
    if (sealed == null) throw const FileSystemException('DPAPI refused');
    await file.parent.create(recursive: true);
    final partial = File('${file.path}.part');
    await partial.writeAsBytes(sealed, flush: true);
    await partial.rename(file.path);
  }

  @override
  Future<void> delete() async {
    if (await file.exists()) await file.delete();
  }

  static Uint8List? _dpapi(List<int> data, {required bool seal}) {
    final input = calloc<CRYPT_INTEGER_BLOB>();
    final entropy = calloc<CRYPT_INTEGER_BLOB>();
    final output = calloc<CRYPT_INTEGER_BLOB>();
    final inputBytes = calloc<Uint8>(data.length);
    final entropyBytes = calloc<Uint8>(_entropy.length);
    try {
      inputBytes.asTypedList(data.length).setAll(0, data);
      entropyBytes.asTypedList(_entropy.length).setAll(0, _entropy);
      input.ref
        ..cbData = data.length
        ..pbData = inputBytes;
      entropy.ref
        ..cbData = _entropy.length
        ..pbData = entropyBytes;
      // CRYPTPROTECT_UI_FORBIDDEN: never show a dialog, fail instead.
      const flags = 0x1;
      final ok = seal
          ? CryptProtectData(
              input,
              nullptr,
              entropy,
              nullptr,
              nullptr,
              flags,
              output,
            )
          : CryptUnprotectData(
              input,
              nullptr,
              entropy,
              nullptr,
              nullptr,
              flags,
              output,
            );
      if (ok == 0) return null;
      final result = Uint8List.fromList(
        output.ref.pbData.asTypedList(output.ref.cbData),
      );
      LocalFree(output.ref.pbData);
      return result;
    } finally {
      // The plain key, when sealing, should not linger in freed memory.
      inputBytes.asTypedList(data.length).fillRange(0, data.length, 0);
      calloc
        ..free(input)
        ..free(entropy)
        ..free(output)
        ..free(inputBytes)
        ..free(entropyBytes);
    }
  }
}
