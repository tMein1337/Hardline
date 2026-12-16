// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/updates/release_signature.dart';

import 'sshsig.dart';

// Made with OpenSSH:
//   ssh-keygen -t ed25519 -f k
//   ssh-keygen -Y sign -f k -n hardline-release SHA256SUMS.txt
const _opensshKey =
    'AAAAC3NzaC1lZDI1NTE5AAAAIPX6A/5SF+jJOLoy/3mruzSJfz86aACfmbU4KXEJrswN';
const _opensshMessage = 'abc123  hardline-1.0.0-windows-setup.exe\n';
const _opensshSignature = '''
-----BEGIN SSH SIGNATURE-----
U1NIU0lHAAAAAQAAADMAAAALc3NoLWVkMjU1MTkAAAAg9foD/lIX6Mk4ujL/eau7NIl/Pz
poAJ+ZtTgpcQmuzA0AAAAQaGFyZGxpbmUtcmVsZWFzZQAAAAAAAAAGc2hhNTEyAAAAUwAA
AAtzc2gtZWQyNTUxOQAAAEAZhLdNhn8Hy80aE6NLGaXVSu15Wi8LpM8Py9MLYoZl06Dinc
n8afK7RsTEuWflwFkSBJW2jbNW6N6Y/TfGBF0A
-----END SSH SIGNATURE-----
''';

void main() {
  Future<bool> check(
    String message,
    String signature, {
    List<String> keys = const [_opensshKey],
    String namespace = kReleaseSignatureNamespace,
  }) => verifyReleaseSignature(
    message: utf8.encode(message),
    signature: signature,
    trustedKeys: keys,
    namespace: namespace,
  );

  test('a signature made by ssh-keygen checks out', () async {
    expect(await check(_opensshMessage, _opensshSignature), isTrue);
  });

  test('a changed file does not', () async {
    expect(
      await check(
        _opensshMessage.replaceFirst('abc', 'abd'),
        _opensshSignature,
      ),
      isFalse,
    );
  });

  test('a key that is not trusted does not', () async {
    expect(
      await check(
        _opensshMessage,
        _opensshSignature,
        keys: kReleaseSigningKeys,
      ),
      isFalse,
    );
  });

  test('another namespace does not', () async {
    expect(
      await check(_opensshMessage, _opensshSignature, namespace: 'file'),
      isFalse,
    );
    final signer = await TestSigner.create();
    final git = await signer.sign(utf8.encode('x'), namespace: 'git');
    expect(await check('x', git, keys: [signer.publicKey]), isFalse);
  });

  test('garbage is simply false', () async {
    for (final junk in [
      '',
      'not a signature',
      '-----BEGIN SSH SIGNATURE-----\nU1NIU0lH\n-----END SSH SIGNATURE-----',
      '-----BEGIN SSH SIGNATURE-----\n!!!\n-----END SSH SIGNATURE-----',
      _opensshSignature.replaceFirst('U1NIU0lHAAAAAQ', 'U1NIU0lHAAAAAg'),
    ]) {
      expect(await check(_opensshMessage, junk), isFalse, reason: junk);
    }
  });

  test('the shipped keys are well-formed ssh-ed25519 keys', () {
    for (final key in kReleaseSigningKeys) {
      final bytes = base64.decode(key);
      expect(bytes.length, 51);
      expect(ascii.decode(bytes.sublist(4, 15)), 'ssh-ed25519');
    }
  });
}
