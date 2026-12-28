// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/noise_filter.dart';
import 'package:hardline/features/voice/voice_prefs_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('FlutterWebRTC.Method');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<Object?> sent;

  setUp(() {
    sent = [];
    NoiseFilter.debugApplies = true;
    NoiseFilter.debugReset();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'hardlineSetNoiseFilter') return null;
      sent.add((call.arguments as Map)['enabled']);
      return {'enabled': sent.last ?? true, 'filtered': 120, 'skipped': 3};
    });
  });
  tearDown(() {
    NoiseFilter.debugApplies = null;
    NoiseFilter.debugReset();
    messenger.setMockMethodCallHandler(channel, null);
  });

  const off = VoicePrefsState(noiseSuppression: false);
  const standard = VoicePrefsState();
  const strong = VoicePrefsState(strongNoiseSuppression: true);
  const strongOff = VoicePrefsState(
    noiseSuppression: false,
    strongNoiseSuppression: true,
  );

  test('the three levels', () {
    expect(off.noiseSuppressionLevel, NoiseSuppressionLevel.off);
    expect(standard.noiseSuppressionLevel, NoiseSuppressionLevel.standard);
    expect(strong.noiseSuppressionLevel, NoiseSuppressionLevel.strong);
    // Off wins, whichever of the two it was before.
    expect(strongOff.noiseSuppressionLevel, NoiseSuppressionLevel.off);
    expect(VoicePrefsState.fromJson(strong.toJson()), strong);
    // Settings from before there was a choice.
    expect(
      VoicePrefsState.fromJson(const {}).noiseSuppressionLevel,
      NoiseSuppressionLevel.standard,
    );
  });

  test('the filter takes the place of the suppressor of WebRTC', () {
    expect(NoiseFilter.wantedBy(strong), isTrue);
    expect(NoiseFilter.webRtcSuppression(strong), isFalse);

    expect(NoiseFilter.wantedBy(standard), isFalse);
    expect(NoiseFilter.webRtcSuppression(standard), isTrue);

    for (final prefs in [off, strongOff]) {
      expect(NoiseFilter.wantedBy(prefs), isFalse);
      expect(NoiseFilter.webRtcSuppression(prefs), isFalse);
    }
  });

  test('where there is no filter, strong is the suppressor of WebRTC', () {
    NoiseFilter.debugApplies = false;
    expect(NoiseFilter.wantedBy(strong), isFalse);
    expect(NoiseFilter.webRtcSuppression(strong), isTrue);
  });

  test('it is switched only when that changes something', () async {
    const call = 'a call';
    // Off is how it starts: nothing to say, and WebRTC stays asleep.
    await NoiseFilter.hold(call, false);
    await NoiseFilter.release(call);
    expect(sent, isEmpty);

    await NoiseFilter.hold(call, true);
    await NoiseFilter.hold(call, true);
    expect(sent, [true]);

    await NoiseFilter.release(call);
    await NoiseFilter.release(call);
    expect(sent, [true, false]);
  });

  test('it stays on while any call holds it', () async {
    const channelCall = 'a voice channel';
    const directCall = 'a one-to-one call';
    await NoiseFilter.hold(channelCall, true);
    await NoiseFilter.hold(directCall, true);
    await NoiseFilter.release(channelCall);
    expect(sent, [true]);

    // One that never held it gives nothing back.
    await NoiseFilter.release(channelCall);
    expect(sent, [true]);

    await NoiseFilter.release(directCall);
    expect(sent, [true, false]);
  });

  test('a call beside one that takes it holds it from then on', () async {
    const directCall = 'a one-to-one call, on standard';
    const channelCall = 'a voice channel, on strong';
    NoiseFilter.attend(directCall);
    expect(sent, isEmpty);

    // Switches the suppressor of WebRTC off for both.
    await NoiseFilter.hold(channelCall, true);
    await NoiseFilter.release(channelCall);
    expect(sent, [true]);

    await NoiseFilter.release(directCall);
    expect(sent, [true, false]);

    // And one that is over is no longer beside anything.
    NoiseFilter.attend(directCall);
    await NoiseFilter.release(directCall);
    await NoiseFilter.hold(channelCall, true);
    await NoiseFilter.release(channelCall);
    expect(sent, [true, false, true, false]);
  });

  test('a switch that failed is tried again', () async {
    const call = 'a call';
    var fail = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (fail) throw PlatformException(code: 'no');
      sent.add((call.arguments as Map)['enabled']);
      return null;
    });
    await NoiseFilter.hold(call, true);
    expect(sent, isEmpty);
    fail = false;
    await NoiseFilter.hold(call, true);
    expect(sent, [true]);

    // Off as well: it must not stay on for the calls after this one.
    fail = true;
    await NoiseFilter.release(call);
    expect(sent, [true]);
    fail = false;
    await NoiseFilter.hold('the next call, on standard', false);
    expect(sent, [true, false]);
    await NoiseFilter.release(call);
    expect(sent, [true, false]);
  });

  test('nothing is sent where there is no filter', () async {
    NoiseFilter.debugApplies = false;
    await NoiseFilter.hold('a call', true);
    expect(sent, isEmpty);
    expect(await NoiseFilter.state(), isNull);
  });

  test('what it has done so far', () async {
    final state = await NoiseFilter.state();
    expect(state, (enabled: true, filtered: 120, skipped: 3));
    // Asking switches nothing.
    expect(sent, [null]);
  });
}
