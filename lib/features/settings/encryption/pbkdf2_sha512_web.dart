// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// PBKDF2 with HMAC-SHA-512, [length] bytes: the web build's version.
///
/// The desktop one (`pbkdf2_sha512.dart`) is fast because it works on 64-bit
/// words, which JavaScript cannot represent. This is the textbook loop over
/// package:crypto instead, much slower, but the same bytes.
Uint8List pbkdf2HmacSha512(
  List<int> password,
  List<int> salt,
  int rounds,
  int length,
) {
  if (rounds < 1) throw ArgumentError.value(rounds, 'rounds');
  final hmac = Hmac(sha512, password);
  final out = Uint8List(length);
  for (var index = 1, offset = 0; offset < length; index++, offset += 64) {
    final counter = Uint8List(4)..buffer.asByteData().setUint32(0, index);
    var u = hmac.convert([...salt, ...counter]).bytes;
    final t = Uint8List.fromList(u);
    for (var round = 1; round < rounds; round++) {
      u = hmac.convert(u).bytes;
      for (var i = 0; i < t.length; i++) {
        t[i] ^= u[i];
      }
    }
    for (var i = 0; i < 64 && offset + i < length; i++) {
      out[offset + i] = t[i];
    }
  }
  return out;
}
