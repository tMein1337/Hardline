// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

/// A throwaway Ed25519 key that signs the way `ssh-keygen -Y sign` does.
class TestSigner {
  TestSigner._(this._pair, this.publicKey);

  static Future<TestSigner> create() async {
    final pair = await Ed25519().newKeyPair();
    final raw = (await pair.extractPublicKey()).bytes;
    return TestSigner._(pair, base64.encode(_blob('ssh-ed25519', raw)));
  }

  final SimpleKeyPair _pair;

  /// As it would stand in a `.pub` file after `ssh-ed25519 `.
  final String publicKey;

  Future<String> sign(
    List<int> message, {
    String namespace = 'hardline-release',
  }) async {
    final digest = hashes.sha512.convert(message).bytes;
    final signed = [
      ...ascii.encode('SSHSIG'),
      ..._string(utf8.encode(namespace)),
      ..._string(const []),
      ..._string(ascii.encode('sha512')),
      ..._string(digest),
    ];
    final signature = await Ed25519().sign(signed, keyPair: _pair);
    final blob = [
      ...ascii.encode('SSHSIG'),
      0, 0, 0, 1, //
      ..._string(base64.decode(publicKey)),
      ..._string(utf8.encode(namespace)),
      ..._string(const []),
      ..._string(ascii.encode('sha512')),
      ..._string(_blob('ssh-ed25519', signature.bytes)),
    ];
    return '-----BEGIN SSH SIGNATURE-----\n'
        '${base64.encode(blob)}\n'
        '-----END SSH SIGNATURE-----\n';
  }
}

List<int> _blob(String type, List<int> data) => [
  ..._string(ascii.encode(type)),
  ..._string(data),
];

List<int> _string(List<int> value) => [
  ...(ByteData(4)..setUint32(0, value.length)).buffer.asUint8List(),
  ...value,
];
