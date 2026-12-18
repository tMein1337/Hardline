// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/encryption/room_key_file.dart';
import 'package:hardline/features/settings/encryption/room_keys.dart';

/// Files written by Element's own exporter, from the test suite of
/// matrix-react-sdk (`test/utils/MegolmExportEncryption-test.ts`). Opening
/// these is the proof that a file moves between the two clients; a round trip
/// through our own code alone would pass with any self-consistent mistake.
const _elementVectors = [
  (
    plain: 'plain',
    passphrase: 'password',
    file:
        '-----BEGIN MEGOLM SESSION DATA-----\n'
        'AXNhbHRzYWx0c2FsdHNhbHSIiIiIiIiIiIiIiIiIiIiIAAAACmIRUW2OjZ3L2l6j9h0lHlV3M2dx\n'
        'cissyYBxjsfsAndErh065A8=\n'
        '-----END MEGOLM SESSION DATA-----',
  ),
  (
    plain: 'Hello, World',
    passphrase: 'betterpassword',
    file:
        '-----BEGIN MEGOLM SESSION DATA-----\n'
        'AW1vcmVzYWx0bW9yZXNhbHT//////////wAAAAAAAAAAAAAD6KyBpe1Niv5M5NPm4ZATsJo5nghk\n'
        'KYu63a0YQ5DRhUWEKk7CcMkrKnAUiZny\n'
        '-----END MEGOLM SESSION DATA-----',
  ),
  (
    plain: 'alphanumericallyalphanumericallyalphanumericallyalphanumerically',
    passphrase: 'SWORDFISH',
    file:
        '-----BEGIN MEGOLM SESSION DATA-----\n'
        'AXllc3NhbHR5Z29vZG5lc3P//////////wAAAAAAAAAAAAAD6OIW+Je7gwvjd4kYrb+49gKCfExw\n'
        'MgJBMD4mrhLkmgAngwR1pHjbWXaoGybtiAYr0moQ93GrBQsCzPbvl82rZhaXO3iH5uHo/RCEpOqp\n'
        'Pgg29363BGR+/Ripq/VCLKGNbw==\n'
        '-----END MEGOLM SESSION DATA-----',
  ),
  (
    plain: 'alphanumericallyalphanumericallyalphanumericallyalphanumerically',
    // Longer than one SHA-512 block, so HMAC hashes the key first.
    passphrase:
        'passwordpasswordpasswordpasswordpasswordpasswordpasswordpasswordpassword'
        'passwordpasswordpasswordpasswordpasswordpasswordpasswordpasswordpassword'
        'passwordpasswordpasswordpasswordpasswordpasswordpasswordpasswordpassword'
        'passwordpasswordpasswordpasswordpassword',
    file:
        '-----BEGIN MEGOLM SESSION DATA-----\n'
        'Af//////////////////////////////////////////AAAD6IAZJy7IQ7Y0idqSw/bmpngEEVVh\n'
        'gsH+8ptgqxw6ZVWQnohr8JsuwH9SwGtiebZuBu5smPCO+RFVWH2cQYslZijXv/BEH/txvhUrrtCd\n'
        'bWnSXS9oymiqwUIGs08sXI33ZA==\n'
        '-----END MEGOLM SESSION DATA-----',
  ),
];

/// PBKDF2 straight from its definition, with the general HMAC — slow, and
/// obviously right, which is what the fast version is checked against.
List<int> _referencePbkdf2(
  List<int> password,
  List<int> salt,
  int rounds,
  int length,
) {
  final hmac = Hmac(sha512, password);
  final out = <int>[];
  for (var index = 1; out.length < length; index++) {
    var u = hmac.convert([
      ...salt,
      (index >> 24) & 0xff,
      (index >> 16) & 0xff,
      (index >> 8) & 0xff,
      index & 0xff,
    ]).bytes;
    final t = List.of(u);
    for (var round = 1; round < rounds; round++) {
      u = hmac.convert(u).bytes;
      for (var i = 0; i < t.length; i++) {
        t[i] ^= u[i];
      }
    }
    out.addAll(t);
  }
  return out.sublist(0, length);
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('pbkdf2HmacSha512', () {
    test('matches the published PBKDF2-HMAC-SHA512 vector', () {
      expect(
        _hex(
          pbkdf2HmacSha512(utf8.encode('password'), utf8.encode('salt'), 1, 64),
        ),
        '867f70cf1ade02cff3752599a3a53dc4af34c7a669815ae5d513554e1c8cf252'
        'c02d470a285a0501bad999bfe943c08f050235d7d68b1da55e63f73b60a57fce',
      );
    });

    test('matches the definition for short and long keys and odd lengths', () {
      for (final password in ['pw', 'x' * 200]) {
        for (final rounds in [1, 2, 300]) {
          for (final length in [32, 64, 100]) {
            expect(
              pbkdf2HmacSha512(
                utf8.encode(password),
                utf8.encode('saltSALT'),
                rounds,
                length,
              ),
              _referencePbkdf2(
                utf8.encode(password),
                utf8.encode('saltSALT'),
                rounds,
                length,
              ),
              reason: '${password.length} chars, $rounds rounds, $length bytes',
            );
          }
        }
      }
    });
  });

  group('decryptRoomKeyFile', () {
    for (final (index, vector) in _elementVectors.indexed) {
      test('opens Element test file ${index + 1}', () {
        expect(
          decryptRoomKeyFile(vector.file, vector.passphrase),
          vector.plain,
        );
      });
    }

    test('refuses the wrong passphrase', () {
      expect(
        () => decryptRoomKeyFile(_elementVectors.first.file, 'nope'),
        throwsA(
          isA<RoomKeyFileException>().having(
            (e) => e.message,
            'message',
            contains('passphrase is wrong'),
          ),
        ),
      );
    });

    test('refuses a file that is not a key export', () {
      expect(
        () => decryptRoomKeyFile('{"hello": "world"}', 'password'),
        throwsA(isA<RoomKeyFileException>()),
      );
    });

    test('refuses a file whose last line is missing', () {
      final cut = _elementVectors.first.file.replaceAll(
        '-----END MEGOLM SESSION DATA-----',
        '',
      );
      expect(
        () => decryptRoomKeyFile(cut, 'password'),
        throwsA(isA<RoomKeyFileException>()),
      );
    });

    test('refuses a changed byte', () {
      final file = encryptRoomKeyFile('[]', 'pw', rounds: 10);
      final lines = file.split('\n');
      final body = base64.decode(lines[1]);
      body[40] ^= 1;
      lines[1] = base64.encode(body);
      expect(
        () => decryptRoomKeyFile(lines.join('\n'), 'pw'),
        throwsA(isA<RoomKeyFileException>()),
      );
    });

    test('refuses an absurd round count instead of running it', () {
      final file = encryptRoomKeyFile('[]', 'pw', rounds: 10);
      final lines = file.split('\n');
      final body = base64.decode(lines[1]);
      body.setRange(33, 37, [0xff, 0xff, 0xff, 0xff]);
      lines[1] = base64.encode(body);
      expect(
        () => decryptRoomKeyFile(lines.join('\n'), 'pw'),
        throwsA(isA<RoomKeyFileException>()),
      );
    });

    test('ignores Windows line endings and surrounding text', () {
      final file = _elementVectors[1].file.replaceAll('\n', '\r\n');
      expect(
        decryptRoomKeyFile('Saved from Element\r\n$file\r\n', 'betterpassword'),
        'Hello, World',
      );
    });
  });

  group('encryptRoomKeyFile', () {
    test('round-trips, with a wide body wrapped into lines', () {
      final plain = jsonEncode(List.generate(50, (i) => {'n': i}));
      final file = encryptRoomKeyFile(plain, 'correct horse', rounds: 10);

      expect(file, startsWith('-----BEGIN MEGOLM SESSION DATA-----\n'));
      expect(file, endsWith('-----END MEGOLM SESSION DATA-----\n'));
      final lines = file.trim().split('\n');
      expect(lines.length, greaterThan(3));
      for (final line in lines.skip(1).take(lines.length - 3)) {
        expect(line.length, 96);
      }
      expect(decryptRoomKeyFile(file, 'correct horse'), plain);
    });

    test(
      'writes byte for byte what Element wrote for the same salt and IV',
      () {
        // Element's second vector: salt "moresaltmoresalt", an IV of eight 0xff
        // and eight 0x00 bytes (bit 63 already clear), 1000 rounds. Feeding the
        // same bytes in as "random" has to reproduce its file exactly; only the
        // line wrapping may differ, which readers ignore.
        final vector = _elementVectors[1];
        final file = encryptRoomKeyFile(
          vector.plain,
          vector.passphrase,
          rounds: 1000,
          random: _FixedRandom([
            ...utf8.encode('moresaltmoresalt'),
            ...List.filled(8, 0xff),
            ...List.filled(8, 0x00),
          ]),
        );
        String body(String f) => f
            .split('\n')
            .where((l) => l.isNotEmpty && !l.startsWith('-----'))
            .join();
        expect(body(file), body(vector.file));
      },
    );

    test('clears bit 63 of the IV', () {
      final file = encryptRoomKeyFile(
        'plain',
        'password',
        rounds: 10,
        random: _FixedRandom(List.filled(32, 0xff)),
      );
      final bytes = base64.decode(file.split('\n')[1]);
      expect(bytes[17 + 8], 0x7f);
    });
  });

  group('room key list', () {
    const key = ExportedRoomKey(
      roomId: '!room:example.org',
      sessionId: 'session',
      senderKey: 'curve',
      sessionKey: 'AQAAAA',
      senderClaimedKeys: {'ed25519': 'edkey'},
      forwardingChain: ['hop'],
    );

    test('writes the fields Element reads', () {
      final decoded = jsonDecode(encodeRoomKeyList([key])) as List;
      expect(decoded.single, {
        'algorithm': 'm.megolm.v1.aes-sha2',
        'room_id': '!room:example.org',
        'sender_key': 'curve',
        'session_id': 'session',
        'session_key': 'AQAAAA',
        'sender_claimed_keys': {'ed25519': 'edkey'},
        'forwarding_curve25519_key_chain': ['hop'],
      });
    });

    test('reads its own output back', () {
      final list = decodeRoomKeyList(encodeRoomKeyList([key]));
      expect(list.total, 1);
      final read = list.keys.single;
      expect(read.roomId, key.roomId);
      expect(read.sessionId, key.sessionId);
      expect(read.senderKey, key.senderKey);
      expect(read.sessionKey, key.sessionKey);
      expect(read.senderClaimedKeys, key.senderClaimedKeys);
      expect(read.forwardingChain, key.forwardingChain);
    });

    test('skips entries it cannot import but counts them', () {
      final list = decodeRoomKeyList(
        jsonEncode([
          key.toJson(),
          {...key.toJson(), 'algorithm': 'm.megolm.v2'},
          {...key.toJson()}..remove('session_key'),
          'not an object',
        ]),
      );
      expect(list.total, 4);
      expect(list.keys, hasLength(1));
    });

    test('takes an entry without the optional fields', () {
      final list = decodeRoomKeyList(
        jsonEncode([
          {
            'algorithm': 'm.megolm.v1.aes-sha2',
            'room_id': '!r:x',
            'session_id': 's',
            'sender_key': 'k',
            'session_key': 'v',
          },
        ]),
      );
      expect(list.keys.single.senderClaimedKeys, isEmpty);
      expect(list.keys.single.forwardingChain, isEmpty);
    });

    test('refuses JSON that is not a list', () {
      expect(
        () => decodeRoomKeyList('{"rooms": {}}'),
        throwsA(isA<RoomKeyFileException>()),
      );
    });
  });
}

/// Hands out [bytes] in order, for a reproducible salt and IV.
class _FixedRandom implements Random {
  _FixedRandom(this.bytes);

  final List<int> bytes;
  var _next = 0;

  @override
  int nextInt(int max) => bytes[_next++] % max;

  @override
  bool nextBool() => throw UnimplementedError();

  @override
  double nextDouble() => throw UnimplementedError();
}
