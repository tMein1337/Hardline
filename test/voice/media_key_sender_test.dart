// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/call_encryption_manager.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

void main() {
  final client = FakeMatrixClient();
  DeviceKeys device(String id, String curve) => DeviceKeys.fromJson({
    'user_id': '@alice:x',
    'device_id': id,
    'algorithms': ['m.olm.v1.curve25519-aes-sha2'],
    'keys': {'curve25519:$id': curve, 'ed25519:$id': 'ed-$id'},
  }, client);
  final known = {
    '@alice:x': DeviceKeysList('@alice:x', client)
      ..deviceKeys = {
        'PHONE': device('PHONE', 'curve-phone'),
        'LAPTOP': device('LAPTOP', 'curve-laptop'),
      },
  };

  ToDeviceEvent event({Map<String, dynamic>? encrypted}) => ToDeviceEvent(
    sender: '@alice:x',
    type: 'io.element.call.encryption_keys',
    content: const {},
    encryptedContent: encrypted,
  );

  test('the device comes from the Olm sender key', () {
    expect(
      mediaKeySenderDevice(
        event(encrypted: {'sender_key': 'curve-laptop'}),
        known,
      ),
      'LAPTOP',
    );
  });

  test('a plain to-device message names no device', () {
    expect(mediaKeySenderDevice(event(), known), isNull);
  });

  test('an unknown sender key names no device', () {
    expect(
      mediaKeySenderDevice(event(encrypted: {'sender_key': 'other'}), known),
      isNull,
    );
    expect(
      mediaKeySenderDevice(event(encrypted: {'sender_key': 'curve-phone'}), {}),
      isNull,
    );
  });
}
