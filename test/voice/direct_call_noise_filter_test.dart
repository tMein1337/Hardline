// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/direct_calls/direct_calls.dart';
import 'package:hardline/features/voice/noise_filter.dart';
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:matrix/src/voip/models/call_options.dart';

import '../support/fake_matrix.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('FlutterWebRTC.Method');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  // What the SDK asks for (`UserMediaConstraints`).
  const asked = <String, dynamic>{
    'audio': {
      'echoCancellation': true,
      'noiseSuppression': true,
      'autoGainControl': false,
    },
    'video': false,
  };

  late List<bool> switched;
  late List<Object?> suppression;
  late bool strong;
  late DirectCalls calls;
  late VoIP voip;
  late Room room;
  var ids = 0;

  CallSession session() => CallSession(
    CallOptions(
      callId: 'call-${ids++}',
      type: CallType.kVoice,
      dir: CallDirection.kIncoming,
      localPartyId: 'ME',
      voip: voip,
      room: room,
      iceServers: const [],
    ),
  );

  setUp(() {
    switched = [];
    suppression = [];
    strong = true;
    NoiseFilter.debugApplies = true;
    NoiseFilter.debugReset();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'hardlineSetNoiseFilter':
          switched.add((call.arguments as Map)['enabled'] as bool);
          return null;
        case 'getUserMedia':
          final constraints = (call.arguments as Map)['constraints'] as Map;
          suppression.add((constraints['audio'] as Map)['noiseSuppression']);
          return {'streamId': 'stream-${suppression.length}'};
      }
      return null;
    });
    final client = FakeMatrixClient()..device = 'ME';
    room = Room(id: '!dm:example.org', client: client);
    calls = DirectCalls(client, strongNoiseSuppression: () => strong);
    voip = VoIP(client, calls);
  });
  tearDown(() {
    calls.dispose();
    NoiseFilter.debugApplies = null;
    NoiseFilter.debugReset();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('a call takes the filter with its microphone, until it ends', () async {
    final call = session();
    await calls.registerListeners(call);
    await calls.mediaDevices.getUserMedia(asked);
    expect(switched, [true]);
    expect(suppression, [false]);

    // Asked again (the camera switched on): still the one hold.
    await calls.mediaDevices.getUserMedia(asked);
    expect(switched, [true]);
    expect(suppression, [false, false]);

    call.setCallState(CallState.kEnded);
    await pumpEventQueue();
    expect(switched, [true, false]);
  });

  test('another call ending does not take it away', () async {
    final call = session();
    await calls.registerListeners(call);
    await calls.mediaDevices.getUserMedia(asked);

    // Turned down as busy: never registered, reported as missed.
    final other = session()..setCallState(CallState.kEnded);
    await calls.handleMissedCall(other);
    await pumpEventQueue();
    expect(switched, [true]);

    call.setCallState(CallState.kEnded);
    await pumpEventQueue();
    expect(switched, [true, false]);
  });

  test('two calls set up at once both count', () async {
    // Two people ring in the same moment: both are registered before either
    // microphone is asked for, and the one registered first is answered.
    final answered = session();
    final other = session();
    await calls.registerListeners(answered);
    await calls.registerListeners(other);
    await calls.mediaDevices.getUserMedia(asked);
    await calls.mediaDevices.getUserMedia(asked);
    expect(switched, [true]);

    other.setCallState(CallState.kEnded);
    await pumpEventQueue();
    expect(switched, [true]);

    answered.setCallState(CallState.kEnded);
    await pumpEventQueue();
    expect(switched, [true, false]);
  });

  testWidgets('a call whose setup failed without ending does not keep it', (
    tester,
  ) async {
    // Registered, then abandoned by the SDK: it never ends and never gets a
    // microphone.
    await calls.registerListeners(session());
    final call = session();
    await calls.registerListeners(call);
    await calls.mediaDevices.getUserMedia(asked);
    expect(switched, [true]);

    call.setCallState(CallState.kEnded);
    await tester.pump();
    expect(switched, [true]);

    await tester.pump(const Duration(seconds: 11));
    expect(switched, [true, false]);
  });

  test(
    'a call over before its microphone is asked for takes nothing',
    () async {
      final call = session();
      await calls.registerListeners(call);
      call.setCallState(CallState.kEnded);
      await pumpEventQueue();
      await calls.mediaDevices.getUserMedia(asked);
      expect(switched, isEmpty);
      expect(suppression, [true]);
    },
  );

  test('a voice channel beside it keeps the filter', () async {
    const voiceChannel = 'a voice channel';
    await NoiseFilter.open(voiceChannel, MicSuppression.filter);
    final call = session();
    await calls.registerListeners(call);
    await calls.mediaDevices.getUserMedia(asked);
    call.setCallState(CallState.kEnded);
    await pumpEventQueue();
    expect(switched, [true]);
    await NoiseFilter.close(voiceChannel);
    expect(switched, [true, false]);
  });

  test('standard and off leave the request alone', () async {
    strong = false;
    await calls.registerListeners(session());
    await calls.mediaDevices.getUserMedia(asked);
    expect(switched, isEmpty);
    expect(suppression, [true]);
  });

  test('a call on standard keeps the filter a voice channel brought', () async {
    strong = false;
    final call = session();
    await calls.registerListeners(call);
    await calls.mediaDevices.getUserMedia(asked);

    // On strong: WebRTC's suppressor is off for both from here.
    const voiceChannel = 'a voice channel';
    await NoiseFilter.open(voiceChannel, MicSuppression.filter);
    await NoiseFilter.close(voiceChannel);
    expect(switched, [true]);

    call.setCallState(CallState.kEnded);
    await pumpEventQueue();
    expect(switched, [true, false]);
  });
}
