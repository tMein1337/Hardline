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

/// PBKDF2 with HMAC-SHA-512, [length] bytes.
///
/// Written out by hand rather than taken from a package because the packages
/// are slow at it: pointycastle needs close to a minute for 500,000 rounds in
/// a release build. The difference is that this precomputes the HMAC's inner
/// and outer states once, so each round is exactly two SHA-512 compressions
/// and allocates nothing — which brings it down to a few seconds.
Uint8List pbkdf2HmacSha512(
  List<int> password,
  List<int> salt,
  int rounds,
  int length,
) {
  if (rounds < 1) throw ArgumentError.value(rounds, 'rounds');

  // HMAC's key, padded to one block (hashed first if longer than one).
  final key = Uint8List(128)
    ..setAll(
      0,
      password.length > 128 ? sha512.convert(password).bytes : password,
    );
  final ipadState = Uint64List.fromList(_sha512Iv);
  final opadState = Uint64List.fromList(_sha512Iv);
  final w = Uint64List(80);
  final block = Uint64List(16);
  for (var i = 0; i < 16; i++) {
    var word = 0;
    for (var j = 0; j < 8; j++) {
      word = (word << 8) | key[i * 8 + j];
    }
    block[i] = word ^ 0x3636363636363636;
  }
  _compress(ipadState, block, w);
  for (var i = 0; i < 16; i++) {
    block[i] ^= 0x3636363636363636 ^ 0x5c5c5c5c5c5c5c5c;
  }
  _compress(opadState, block, w);

  final hmac = Hmac(sha512, password);
  final out = Uint8List(length);
  final u = Uint64List(8);
  final t = Uint64List(8);
  final state = Uint64List(8);

  for (var index = 1, offset = 0; offset < length; index++, offset += 64) {
    // U1 = HMAC(P, S || INT(i)). Its message has an arbitrary length, so it
    // goes through the general HMAC; every later round hashes exactly 64
    // bytes and takes the fast path.
    final first = hmac.convert([...salt, ..._uint32(index)]).bytes;
    for (var i = 0; i < 8; i++) {
      var word = 0;
      for (var j = 0; j < 8; j++) {
        word = (word << 8) | first[i * 8 + j];
      }
      u[i] = word;
      t[i] = word;
    }

    for (var round = 1; round < rounds; round++) {
      // Inner hash: (key ^ ipad) block already absorbed; this block is U,
      // the padding bit, and the total length of 128 + 64 bytes in bits.
      state.setAll(0, ipadState);
      _fillPaddedBlock(block, u);
      _compress(state, block, w);
      // Outer hash over the inner digest, the same shape.
      _fillPaddedBlock(block, state);
      state.setAll(0, opadState);
      _compress(state, block, w);
      for (var i = 0; i < 8; i++) {
        u[i] = state[i];
        t[i] ^= state[i];
      }
    }

    for (var i = 0; i < 8; i++) {
      for (var j = 0; j < 8; j++) {
        final at = offset + i * 8 + j;
        if (at < length) out[at] = (t[i] >>> (56 - 8 * j)) & 0xff;
      }
    }
  }
  return out;
}

/// One SHA-512 block holding a 64-byte message that follows a 128-byte one:
/// the message, the 0x80 marker, zeros, and 1536 as the bit length.
void _fillPaddedBlock(Uint64List block, Uint64List message) {
  for (var i = 0; i < 8; i++) {
    block[i] = message[i];
  }
  block[8] = 0x8000000000000000;
  for (var i = 9; i < 15; i++) {
    block[i] = 0;
  }
  block[15] = (128 + 64) * 8;
}

void _compress(Uint64List state, Uint64List block, Uint64List w) {
  for (var t = 0; t < 16; t++) {
    w[t] = block[t];
  }
  for (var t = 16; t < 80; t++) {
    final x = w[t - 2];
    final y = w[t - 15];
    final s1 = ((x >>> 19) | (x << 45)) ^ ((x >>> 61) | (x << 3)) ^ (x >>> 6);
    final s0 = ((y >>> 1) | (y << 63)) ^ ((y >>> 8) | (y << 56)) ^ (y >>> 7);
    w[t] = s1 + w[t - 7] + s0 + w[t - 16];
  }

  var a = state[0];
  var b = state[1];
  var c = state[2];
  var d = state[3];
  var e = state[4];
  var f = state[5];
  var g = state[6];
  var h = state[7];
  for (var t = 0; t < 80; t++) {
    final bsig1 =
        ((e >>> 14) | (e << 50)) ^
        ((e >>> 18) | (e << 46)) ^
        ((e >>> 41) | (e << 23));
    final ch = (e & f) ^ (~e & g);
    final temp1 = h + bsig1 + ch + _sha512K[t] + w[t];
    final bsig0 =
        ((a >>> 28) | (a << 36)) ^
        ((a >>> 34) | (a << 30)) ^
        ((a >>> 39) | (a << 25));
    final maj = (a & b) ^ (a & c) ^ (b & c);
    final temp2 = bsig0 + maj;
    h = g;
    g = f;
    f = e;
    e = d + temp1;
    d = c;
    c = b;
    b = a;
    a = temp1 + temp2;
  }
  state[0] += a;
  state[1] += b;
  state[2] += c;
  state[3] += d;
  state[4] += e;
  state[5] += f;
  state[6] += g;
  state[7] += h;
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

const _sha512Iv = [
  0x6a09e667f3bcc908,
  0xbb67ae8584caa73b,
  0x3c6ef372fe94f82b,
  0xa54ff53a5f1d36f1,
  0x510e527fade682d1,
  0x9b05688c2b3e6c1f,
  0x1f83d9abfb41bd6b,
  0x5be0cd19137e2179,
];

final _sha512K = Uint64List.fromList(const [
  0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, //
  0xe9b5dba58189dbbc, 0x3956c25bf348b538, 0x59f111f1b605d019,
  0x923f82a4af194f9b, 0xab1c5ed5da6d8118, 0xd807aa98a3030242,
  0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
  0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235,
  0xc19bf174cf692694, 0xe49b69c19ef14ad2, 0xefbe4786384f25e3,
  0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65, 0x2de92c6f592b0275,
  0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
  0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f,
  0xbf597fc7beef0ee4, 0xc6e00bf33da88fc2, 0xd5a79147930aa725,
  0x06ca6351e003826f, 0x142929670a0e6e70, 0x27b70a8546d22ffc,
  0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
  0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6,
  0x92722c851482353b, 0xa2bfe8a14cf10364, 0xa81a664bbc423001,
  0xc24b8b70d0f89791, 0xc76c51a30654be30, 0xd192e819d6ef5218,
  0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
  0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99,
  0x34b0bcb5e19b48a8, 0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb,
  0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3, 0x748f82ee5defb2fc,
  0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
  0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915,
  0xc67178f2e372532b, 0xca273eceea26619c, 0xd186b8c721c0c207,
  0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178, 0x06f067aa72176fba,
  0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
  0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc,
  0x431d67c49c100d4c, 0x4cc5d4becb3e42b6, 0x597f299cfc657e2a,
  0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
]);
