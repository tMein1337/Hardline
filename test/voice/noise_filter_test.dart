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

  test('the level is what suppresses the microphone', () {
    expect(NoiseFilter.suppressionOf(off), MicSuppression.none);
    expect(NoiseFilter.suppressionOf(strongOff), MicSuppression.none);
    expect(NoiseFilter.suppressionOf(standard), MicSuppression.webRtc);
    expect(NoiseFilter.suppressionOf(strong), MicSuppression.filter);
  });

  const channel1 = 'a voice channel';
  const direct = 'a one-to-one call';

  test('a lone call gets what it asks for', () async {
    // Off is how it starts: nothing to say, and WebRTC stays asleep.
    await NoiseFilter.open(channel1, MicSuppression.none);
    await NoiseFilter.open(channel1, MicSuppression.webRtc);
    expect(sent, isEmpty);

    await NoiseFilter.open(channel1, MicSuppression.filter);
    await NoiseFilter.open(channel1, MicSuppression.filter, reopened: false);
    expect(sent, [true]);

    await NoiseFilter.open(channel1, MicSuppression.webRtc);
    expect(sent, [true, false]);

    await NoiseFilter.open(channel1, MicSuppression.filter);
    await NoiseFilter.open(channel1, MicSuppression.none, reopened: false);
    expect(sent, [true, false, true, false]);

    await NoiseFilter.open(channel1, MicSuppression.filter);
    await NoiseFilter.close(channel1);
    await NoiseFilter.close(channel1);
    expect(sent, [true, false, true, false, true, false]);
  });

  test('it stays on while any call runs on it', () async {
    await NoiseFilter.open(channel1, MicSuppression.filter);
    await NoiseFilter.open(direct, MicSuppression.filter);
    await NoiseFilter.close(channel1);
    expect(sent, [true]);
    await NoiseFilter.close(direct);
    expect(sent, [true, false]);
  });

  test('a call that lost the suppressor of WebRTC to one beside it keeps '
      'the filter', () async {
    await NoiseFilter.open(direct, MicSuppression.webRtc);
    // Has WebRTC's suppressor stand down, for both.
    await NoiseFilter.open(channel1, MicSuppression.filter);
    await NoiseFilter.close(channel1);
    expect(sent, [true]);
    await NoiseFilter.close(direct);
    expect(sent, [true, false]);
  });

  test('so does one that opens beside a call on the filter', () async {
    await NoiseFilter.open(direct, MicSuppression.filter);
    // Its own request can be undone whenever the other call renegotiates.
    await NoiseFilter.open(channel1, MicSuppression.webRtc);
    await NoiseFilter.close(direct);
    expect(sent, [true]);

    // Alone now, and its microphone opened again: WebRTC's suppressor is on.
    await NoiseFilter.open(channel1, MicSuppression.webRtc);
    expect(sent, [true, false]);
  });

  test('once every call asks for the suppressor of WebRTC again, the filter '
      'goes', () async {
    await NoiseFilter.open(direct, MicSuppression.webRtc);
    await NoiseFilter.open(channel1, MicSuppression.filter);
    expect(sent, [true]);
    // Strong back to standard: the voice channel opens its microphone again,
    // which switches WebRTC's suppressor on for both.
    await NoiseFilter.open(channel1, MicSuppression.webRtc);
    expect(sent, [true, false]);
  });

  test('not while that waits for a muted microphone', () async {
    await NoiseFilter.open(direct, MicSuppression.webRtc);
    await NoiseFilter.open(channel1, MicSuppression.filter);
    await NoiseFilter.open(channel1, MicSuppression.webRtc, reopened: false);
    expect(sent, [true]);
    await NoiseFilter.close(channel1);
    expect(sent, [true]);
    await NoiseFilter.close(direct);
    expect(sent, [true, false]);
  });

  test('a call with noise suppression off is not kept on the filter', () async {
    await NoiseFilter.open(direct, MicSuppression.filter);
    await NoiseFilter.open(channel1, MicSuppression.none);
    await NoiseFilter.close(direct);
    expect(sent, [true, false]);
  });

  test('a switch that failed is tried again', () async {
    var fail = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (fail) throw PlatformException(code: 'no');
      sent.add((call.arguments as Map)['enabled']);
      return null;
    });
    await NoiseFilter.open(direct, MicSuppression.filter);
    expect(sent, isEmpty);
    fail = false;
    await NoiseFilter.open(direct, MicSuppression.filter);
    expect(sent, [true]);

    // Off as well: it must not stay on for the calls after this one.
    fail = true;
    await NoiseFilter.close(direct);
    expect(sent, [true]);
    fail = false;
    await NoiseFilter.open(channel1, MicSuppression.webRtc);
    expect(sent, [true, false]);
    await NoiseFilter.close(channel1);
    expect(sent, [true, false]);
  });

  test('nothing is sent where there is no filter', () async {
    NoiseFilter.debugApplies = false;
    await NoiseFilter.open('a call', MicSuppression.filter);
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
