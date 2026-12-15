// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Checking that a release's `SHA256SUMS.txt` was signed by the maintainer.
///
/// The checksums alone come from the same release page as the files they
/// describe, so whoever can change a release can change both. The signature
/// is made on the maintainer's own machine with the SSH key that also signs
/// the release tags; the private key never touches GitHub:
///
/// ```sh
/// ssh-keygen -Y sign -f ~/.ssh/<key> -n hardline-release SHA256SUMS.txt
/// ```
///
/// That writes `SHA256SUMS.txt.sig` in OpenSSH's SSHSIG format
/// (https://github.com/openssh/openssh-portable/blob/master/PROTOCOL.sshsig),
/// which this file reads and checks against [kReleaseSigningKeys].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';

/// The namespace the signature has to be made for, so a signature over the
/// same bytes for another purpose (a git commit, a file) does not count.
const kReleaseSignatureNamespace = 'hardline-release';

/// The maintainer's SSH signing keys (`ssh-ed25519`, base64 as in a `.pub`
/// file). The same keys sign the release tags.
const kReleaseSigningKeys = [
  // SHA256:iKDbTWkR/L3lpRiMBRb3gFVBqqnazK5umzKyNJng2c8
  'AAAAC3NzaC1lZDI1NTE5AAAAIMzDrK93aUguQydZ0HQVI0fIuyJEoiVVol37fSU4FgWu',
  // SHA256:8eMYVdodwkKzNsKlTtp17FAyfBhxDULg+dsJlIbiprQ
  'AAAAC3NzaC1lZDI1NTE5AAAAIDnDr5zBv0Q75YJvMph6hPCYpZKnsyI/CPNrUV1yPLwH',
];

/// Whether [signature], the text of a `.sig` file, is a valid SSHSIG
/// signature over [message] in [namespace] by one of [trustedKeys].
///
/// Anything malformed, any other algorithm, namespace or key, is simply
/// false: there is no partially valid signature.
Future<bool> verifyReleaseSignature({
  required List<int> message,
  required String signature,
  List<String> trustedKeys = kReleaseSigningKeys,
  String namespace = kReleaseSignatureNamespace,
}) async {
  try {
    final blob = _unarmor(signature);
    if (blob == null) return false;
    final reader = _Reader(blob);
    if (!_equal(reader.bytes(6), _magic)) return false;
    if (reader.uint32() != 1) return false;
    final publicKey = reader.string();
    final signedNamespace = reader.string();
    final reserved = reader.string();
    final hashAlgorithm = reader.string();
    final signatureBlob = reader.string();
    if (!reader.done) return false;

    if (utf8.decode(signedNamespace) != namespace) return false;
    final trusted = trustedKeys.any(
      (key) => _equal(base64.decode(key), publicKey),
    );
    if (!trusted) return false;

    final keyReader = _Reader(publicKey);
    if (utf8.decode(keyReader.string()) != 'ssh-ed25519') return false;
    final rawKey = keyReader.string();
    if (!keyReader.done || rawKey.length != 32) return false;

    final sigReader = _Reader(signatureBlob);
    if (utf8.decode(sigReader.string()) != 'ssh-ed25519') return false;
    final rawSignature = sigReader.string();
    if (!sigReader.done || rawSignature.length != 64) return false;

    final digest = switch (utf8.decode(hashAlgorithm)) {
      'sha512' => hashes.sha512.convert(message).bytes,
      'sha256' => hashes.sha256.convert(message).bytes,
      _ => null,
    };
    if (digest == null) return false;

    final signed = BytesBuilder(copy: false)
      ..add(_magic)
      ..add(_string(utf8.encode(namespace)))
      ..add(_string(reserved))
      ..add(_string(hashAlgorithm))
      ..add(_string(digest));

    return await DartEd25519().verify(
      signed.takeBytes(),
      signature: Signature(
        rawSignature,
        publicKey: SimplePublicKey(rawKey, type: KeyPairType.ed25519),
      ),
    );
  } on FormatException {
    return false;
  } on RangeError {
    return false;
  }
}

final _magic = ascii.encode('SSHSIG');

Uint8List? _unarmor(String text) {
  const begin = '-----BEGIN SSH SIGNATURE-----';
  const end = '-----END SSH SIGNATURE-----';
  final start = text.indexOf(begin);
  final stop = text.indexOf(end);
  if (start < 0 || stop < start) return null;
  final body = text
      .substring(start + begin.length, stop)
      .replaceAll(RegExp(r'\s'), '');
  return base64.decode(body);
}

List<int> _string(List<int> value) => [
  ...(ByteData(4)..setUint32(0, value.length)).buffer.asUint8List(),
  ...value,
];

bool _equal(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Reads the SSH wire format: big-endian lengths before byte strings.
class _Reader {
  _Reader(this._data);

  final Uint8List _data;
  var _offset = 0;

  bool get done => _offset == _data.length;

  Uint8List bytes(int length) {
    if (length < 0 || _offset + length > _data.length) {
      throw RangeError('truncated');
    }
    final out = Uint8List.sublistView(_data, _offset, _offset + length);
    _offset += length;
    return out;
  }

  int uint32() => ByteData.sublistView(bytes(4)).getUint32(0);

  Uint8List string() => bytes(uint32());
}
