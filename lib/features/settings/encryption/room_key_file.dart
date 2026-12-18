// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The passphrase-protected file that room keys travel in between clients.
///
/// This is the format Element, Element X, FluffyChat and the other Matrix
/// clients read and write ("MEGOLM SESSION DATA"), described in the spec under
/// "Key exports". A file made here opens there and the other way round, which
/// is the whole point of it: the format is not ours to improve.
///
/// Layout, before the base64 armour:
///
///   1 byte   version, always 1
///  16 bytes  salt for PBKDF2
///  16 bytes  IV for AES-CTR, bit 63 cleared
///   4 bytes  PBKDF2 rounds, big-endian
///   n bytes  the JSON list of sessions, AES-256-CTR
///  32 bytes  HMAC-SHA-256 over everything before it
///
/// PBKDF2 (HMAC-SHA-512) stretches the passphrase to 512 bits: the first half
/// is the AES key, the second the HMAC key.
///
/// Pure Dart and free of Flutter, so it runs inside `Isolate.run` — 500,000
/// rounds of PBKDF2 is a couple of seconds of arithmetic that must not happen
/// on the thread drawing the window — and is testable without a device.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart' show AESEngine, KeyParameter;
import '../../../l10n/l10n.dart';
// The fast PBKDF2 works on 64-bit integers, which JavaScript does not have.
import 'pbkdf2_sha512.dart'
    if (dart.library.js_interop) 'pbkdf2_sha512_web.dart';

export 'pbkdf2_sha512.dart'
    if (dart.library.js_interop) 'pbkdf2_sha512_web.dart';

/// What Element writes, and what this app writes too. The file says how many
/// rounds it was made with, so importing honours whatever the other client
/// chose.
const kRoomKeyExportRounds = 500000;

/// The most rounds an import will run. The count is read from the file before
/// anything in it can be checked, and up to 2^32 rounds would keep a core busy
/// for hours with nothing to cancel; ten times what Element writes is still
/// well past anything a real client chooses.
const kMaxRoomKeyFileRounds = 10 * kRoomKeyExportRounds;

const _header = '-----BEGIN MEGOLM SESSION DATA-----';
const _trailer = '-----END MEGOLM SESSION DATA-----';

/// Line length of the base64 body. Element wraps at 96 characters (72 bytes);
/// readers ignore line breaks, so this only matters for looking the same.
const _lineLength = 96;

/// A file that is not a key export, is damaged, or was locked with a different
/// passphrase. [message] is a finished sentence for the user.
class RoomKeyFileException implements Exception {
  const RoomKeyFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Encrypts [plaintext] (the JSON list of sessions) into the armoured text of
/// a key export file.
///
/// [random] is for tests that need a fixed salt and IV; everything else gets
/// a secure generator.
String encryptRoomKeyFile(
  String plaintext,
  String passphrase, {
  int rounds = kRoomKeyExportRounds,
  Random? random,
}) {
  final rng = random ?? Random.secure();
  final salt = _randomBytes(rng, 16);
  final iv = _randomBytes(rng, 16);
  // Clear bit 63, as Element does: the counter lives in the low 64 bits and
  // would otherwise be able to carry into the nonce half. Kept for byte-for-
  // byte agreement with other writers more than for safety at these sizes.
  iv[8] &= 0x7f;

  final keys = _deriveKeys(passphrase, salt, rounds);
  final ciphertext = _aesCtr(keys.aes, iv, utf8.encode(plaintext));

  final body = BytesBuilder(copy: false)
    ..addByte(1)
    ..add(salt)
    ..add(iv)
    ..add(_uint32(rounds))
    ..add(ciphertext);
  final signed = body.takeBytes();
  final mac = Hmac(sha256, keys.hmac).convert(signed).bytes;

  return _armour(Uint8List.fromList([...signed, ...mac]));
}

/// Opens an armoured key export with [passphrase] and returns the JSON inside.
///
/// Throws [RoomKeyFileException] for anything that is not a readable export,
/// including the wrong passphrase — which looks exactly like a damaged file,
/// since all the HMAC can say is that the bytes do not match.
String decryptRoomKeyFile(String file, String passphrase) {
  final data = _unarmour(file);
  if (data.isEmpty || data[0] != 1) {
    throw RoomKeyFileException(l10n.keyFileUsesVersion);
  }
  // version + salt + iv + rounds + hmac, with an empty ciphertext.
  if (data.length < 1 + 16 + 16 + 4 + 32) {
    throw RoomKeyFileException(l10n.keyFileTooShort);
  }

  final salt = data.sublist(1, 17);
  final iv = data.sublist(17, 33);
  final rounds = ByteData.sublistView(data, 33, 37).getUint32(0);
  final ciphertext = data.sublist(37, data.length - 32);
  final mac = data.sublist(data.length - 32);
  if (rounds == 0 || rounds > kMaxRoomKeyFileRounds) {
    throw RoomKeyFileException(l10n.keyFileDamaged);
  }

  final keys = _deriveKeys(passphrase, salt, rounds);
  final expected = Hmac(
    sha256,
    keys.hmac,
  ).convert(data.sublist(0, data.length - 32)).bytes;
  if (!_constantTimeEquals(mac, expected)) {
    throw RoomKeyFileException(l10n.passphraseWrongFileHas);
  }

  try {
    return utf8.decode(_aesCtr(keys.aes, iv, ciphertext));
  } on FormatException {
    throw RoomKeyFileException(l10n.keyFileDamaged);
  }
}

({Uint8List aes, Uint8List hmac}) _deriveKeys(
  String passphrase,
  List<int> salt,
  int rounds,
) {
  final derived = pbkdf2HmacSha512(utf8.encode(passphrase), salt, rounds, 64);
  return (aes: derived.sublist(0, 32), hmac: derived.sublist(32));
}

/// AES-256 in counter mode as WebCrypto does it with `length: 64`, which is
/// what Element uses: [iv] is the first counter block, and only its low 64
/// bits count up, wrapping without carrying into the high half.
///
/// Written out because the generic CTR mode (pointycastle's SIC) carries
/// across all 128 bits. The two agree as long as the low half never wraps —
/// which is why writers clear bit 63 — but a file from a writer that did not,
/// such as Element's own test vectors, decrypts to garbage after the wrap.
Uint8List _aesCtr(Uint8List key, Uint8List iv, List<int> input) {
  final aes = AESEngine()..init(true, KeyParameter(key));
  final counter = Uint8List.fromList(iv);
  final stream = Uint8List(16);
  final output = Uint8List(input.length);
  for (var offset = 0; offset < input.length; offset += 16) {
    aes.processBlock(counter, 0, stream, 0);
    final end = min(offset + 16, input.length);
    for (var i = offset; i < end; i++) {
      output[i] = input[i] ^ stream[i - offset];
    }
    for (var i = 15; i >= 8; i--) {
      counter[i] = (counter[i] + 1) & 0xff;
      if (counter[i] != 0) break;
    }
  }
  return output;
}

String _armour(Uint8List data) {
  final encoded = base64.encode(data);
  final lines = StringBuffer('$_header\n');
  for (var i = 0; i < encoded.length; i += _lineLength) {
    lines.writeln(encoded.substring(i, min(i + _lineLength, encoded.length)));
  }
  lines.writeln(_trailer);
  return lines.toString();
}

Uint8List _unarmour(String file) {
  final lines = const LineSplitter().convert(file).map((l) => l.trim());
  final body = StringBuffer();
  var inside = false;
  var closed = false;
  for (final line in lines) {
    if (!inside) {
      inside = line == _header;
      continue;
    }
    if (line == _trailer) {
      closed = true;
      break;
    }
    body.write(line);
  }
  if (!inside) {
    throw RoomKeyFileException(l10n.notRoomKeyFile(_header));
  }
  if (!closed) {
    throw RoomKeyFileException(l10n.keyFileCutOff);
  }
  try {
    return base64.decode(body.toString().replaceAll(RegExp(r'\s'), ''));
  } on FormatException {
    throw RoomKeyFileException(l10n.keyFileDamaged);
  }
}

Uint8List _randomBytes(Random rng, int length) =>
    Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));

Uint8List _uint32(int value) =>
    Uint8List(4)..buffer.asByteData().setUint32(0, value);

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
