// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/loopback_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('FlutterWebRTC.Method');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test("the sound carries the microphone's switches", () async {
    MethodCall? started;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'hardlineStartLoopbackAudio') return null;
      started = call;
      return {'streamId': 'stream-a', 'trackId': 'track-a'};
    });

    final stream = await LoopbackAudio.start(
      '1234',
      echoCancellation: false,
      noiseSuppression: true,
      autoGainControl: false,
      highPassFilter: true,
    );

    expect(started!.arguments, {
      'sourceId': '1234',
      'echoCancellation': false,
      'noiseSuppression': true,
      'autoGainControl': false,
      'highPassFilter': true,
    });
    expect(stream!.id, 'stream-a');
    expect(stream.getAudioTracks().single.id, 'track-a');
    expect(stream.getVideoTracks(), isEmpty);
  });

  test('stopping names the recording', () async {
    MethodCall? stopped;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'hardlineStopLoopbackAudio') stopped = call;
      return null;
    });
    await LoopbackAudio.stop('track-a');
    expect(
      stopped?.arguments,
      LoopbackAudio.applies ? {'trackId': 'track-a'} : isNull,
    );
  });

  test('a source without sound is null', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(
      await LoopbackAudio.start(
        '1234',
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
        highPassFilter: true,
      ),
      isNull,
    );
  });
}
