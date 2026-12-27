// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/audio_device_wake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('FlutterWebRTC.Method');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const parameters = <String, Object?>{
    'transactionId': '',
    'rtcp': {'cname': '', 'reducedSize': false},
    'headerExtensions': <Object?>[],
    'encodings': <Object?>[],
    'codecs': <Object?>[],
  };
  late List<String> calls;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        // Already awake: a microphone is listed.
        'getSources' => {
          'sources': [
            {'deviceId': 'mic', 'label': 'Mic', 'kind': 'audioinput'},
          ],
        },
        'createPeerConnection' => {'peerConnectionId': 'waker'},
        'addTransceiver' => {
          'transceiverId': 't',
          'mid': '',
          'direction': 'recvonly',
          'sender': {
            'senderId': 's',
            'ownsTrack': true,
            'track': <String, Object?>{},
            'rtpParameters': parameters,
          },
          'receiver': {
            'receiverId': 'r',
            'rtpParameters': parameters,
            'track': {
              'id': 'a',
              'label': 'a',
              'kind': 'audio',
              'enabled': true,
            },
          },
        },
        _ => null,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('an awake module is used as it is', () async {
    await withAudioDevicesAwake(() async => calls.add('body'));

    expect(calls, contains('body'));
    expect(calls, isNot(contains('createPeerConnection')));
  });

  test('hold keeps the module awake itself until the body is done', () async {
    await withAudioDevicesAwake(hold: true, () async => calls.add('body'));

    final body = calls.indexOf('body');
    expect(calls.indexOf('addTransceiver'), inInclusiveRange(0, body));
    expect(calls.indexOf('peerConnectionClose'), greaterThan(body));
  });
}
