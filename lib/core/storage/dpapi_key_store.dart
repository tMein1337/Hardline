// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:win32/win32.dart';

import 'system_key.dart';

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
