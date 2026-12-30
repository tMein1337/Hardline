// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/audio_level_sampler.dart';
import 'package:hardline/features/voice/noise_gate.dart';
import 'package:hardline/features/voice/push_to_talk.dart';
import 'package:hardline/features/voice/voice_prefs_state.dart';

/// Stands in for the runner's raw-input watch.
class _FakeSource implements PushToTalkSource {
  final controller = StreamController<bool>.broadcast(sync: true);
  final armed = <int>[];
  bool refuse = false;

  @override
  Stream<bool> get presses => controller.stream;

  @override
  Future<bool> arm(int key) async {
    armed.add(key);
    return !refuse;
  }

  @override
  Future<void> dispose() => controller.close();
}

void main() {
  group('PushToTalkLatch', () {
    // `testWidgets` for its fake clock: the tail is a Timer.
    testWidgets('stays open for the release delay, then shuts', (tester) async {
      final latch = PushToTalkLatch(
        releaseDelay: () => const Duration(milliseconds: 200),
      );
      addTearDown(latch.dispose);

      latch.press();
      expect(latch.value, isTrue);

      latch.release();
      await tester.pump(const Duration(milliseconds: 199));
      expect(latch.value, isTrue, reason: 'the last word is still going out');

      await tester.pump(const Duration(milliseconds: 1));
      expect(latch.value, isFalse);
    });

    testWidgets('pressing again during the tail keeps it open', (tester) async {
      final latch = PushToTalkLatch(
        releaseDelay: () => const Duration(milliseconds: 200),
      );
      addTearDown(latch.dispose);

      latch.press();
      latch.release();
      await tester.pump(const Duration(milliseconds: 150));
      latch.press();
      await tester.pump(const Duration(milliseconds: 500));

      expect(latch.value, isTrue);
    });

    test('no delay shuts at once', () {
      final latch = PushToTalkLatch(releaseDelay: () => Duration.zero);
      addTearDown(latch.dispose);
      final changes = <bool>[];
      latch.addListener(() => changes.add(latch.value));

      latch.press();
      latch.release();

      expect(changes, [true, false]);
    });

    testWidgets('reset skips the tail', (tester) async {
      final latch = PushToTalkLatch(
        releaseDelay: () => const Duration(seconds: 1),
      );
      addTearDown(latch.dispose);

      latch.press();
      latch.release();
      latch.reset();

      expect(latch.value, isFalse);
      // And the cancelled tail does not fire into a later press.
      latch.press();
      await tester.pump(const Duration(seconds: 2));
      expect(latch.value, isTrue);
    });

    test('key repeat is not news', () {
      final latch = PushToTalkLatch(releaseDelay: () => Duration.zero);
      addTearDown(latch.dispose);
      var notified = 0;
      latch.addListener(() => notified++);

      latch.press();
      latch.press();
      latch.press();

      expect(notified, 1);
    });
  });

  group('keys', () {
    test('letters, digits and function keys are their Win32 codes', () {
      expect(pushToTalkKeyFor(LogicalKeyboardKey.keyV), 0x56);
      expect(pushToTalkKeyFor(LogicalKeyboardKey.digit4), 0x34);
      expect(pushToTalkKeyFor(LogicalKeyboardKey.f1), 0x70);
      expect(pushToTalkKeyFor(LogicalKeyboardKey.f24), 0x87);
    });

    test('left and right modifiers are kept apart', () {
      expect(pushToTalkKeyFor(LogicalKeyboardKey.shiftLeft), 0xA0);
      expect(pushToTalkKeyFor(LogicalKeyboardKey.shiftRight), 0xA1);
      expect(pushToTalkKeyFor(LogicalKeyboardKey.controlLeft), 0xA2);
      expect(pushToTalkKeyFor(LogicalKeyboardKey.altRight), 0xA5);
    });

    test('Escape cancels the capture and is never a key', () {
      expect(pushToTalkKeyFor(LogicalKeyboardKey.escape), isNull);
      expect(pushToTalkKeyFor(LogicalKeyboardKey.enter), isNull);
    });

    test('only the middle and side mouse buttons', () {
      expect(pushToTalkButtonFor(kPrimaryMouseButton), isNull);
      expect(pushToTalkButtonFor(kSecondaryMouseButton), isNull);
      expect(pushToTalkButtonFor(kMiddleMouseButton), PushToTalkMouse.middle);
      expect(pushToTalkButtonFor(kBackMouseButton), PushToTalkMouse.back);
      expect(pushToTalkButtonFor(kForwardMouseButton), PushToTalkMouse.forward);
    });

    test('labels', () {
      expect(pushToTalkKeyLabel(0x56), 'V');
      expect(pushToTalkTypes(0x56), isTrue);
      expect(pushToTalkTypes(0x7C), isFalse);
      expect(pushToTalkTypes(0xA0), isFalse);
      expect(pushToTalkTypes(PushToTalkMouse.back), isFalse);
      expect(pushToTalkKeyLabel(0x7C), 'F13');
      expect(pushToTalkKeyLabel(0xA0), 'Left Shift');
      expect(pushToTalkKeyLabel(PushToTalkMouse.back), 'Mouse button 4');
      expect(pushToTalkKeyLabel(0), 'Not set');
    });
  });

  group('PushToTalkBinder', () {
    late _FakeSource source;
    late PushToTalkLatch latch;
    late PushToTalkBinder binder;

    setUp(() {
      source = _FakeSource();
      latch = PushToTalkLatch(releaseDelay: () => Duration.zero);
      binder = PushToTalkBinder(source: source, latch: latch);
    });

    tearDown(() async {
      await binder.dispose();
      latch.dispose();
      await source.dispose();
    });

    test('watches the key only during a call', () async {
      binder.apply(enabled: true, key: 0x56, inCall: false);
      await pumpEventQueue();
      expect(source.armed, isEmpty);

      binder.apply(enabled: true, key: 0x56, inCall: true);
      await pumpEventQueue();
      expect(source.armed, [0x56]);

      binder.apply(enabled: true, key: 0x56, inCall: false);
      await pumpEventQueue();
      expect(source.armed, [0x56, 0]);
    });

    test('switched off, nothing is watched', () async {
      binder.apply(enabled: false, key: 0x56, inCall: true);
      await pumpEventQueue();
      expect(source.armed, isEmpty);
    });

    test('presses drive the latch while armed', () async {
      binder.apply(enabled: true, key: 0x56, inCall: true);
      await pumpEventQueue();

      source.controller.add(true);
      expect(latch.value, isTrue);
      source.controller.add(false);
      expect(latch.value, isFalse);
    });

    test('leaving the call lets go of a held key at once', () async {
      binder.apply(enabled: true, key: 0x56, inCall: true);
      await pumpEventQueue();
      source.controller.add(true);

      binder.apply(enabled: true, key: 0x56, inCall: false);

      expect(latch.value, isFalse);
    });

    test('a refusal is reported', () async {
      source.refuse = true;
      binder.apply(enabled: true, key: 0x56, inCall: true);
      await pumpEventQueue();

      expect(binder.failed.value, isTrue);
    });

    test('disposing stops watching', () async {
      binder.apply(enabled: true, key: 0x56, inCall: true);
      await pumpEventQueue();

      await binder.dispose();

      expect(source.armed.last, 0);
    });
  });

  group('InAppPushToTalkSource', () {
    testWidgets('reports the chosen key and lets others through', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox());
      final source = InAppPushToTalkSource();
      final presses = <bool>[];
      final subscription = source.presses.listen(presses.add);
      addTearDown(() async {
        await subscription.cancel();
        await source.dispose();
      });

      await source.arm(0x56);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.pump();

      expect(presses, [true, false]);
    });

    testWidgets('reports a side mouse button', (tester) async {
      await tester.pumpWidget(const SizedBox.expand());
      final source = InAppPushToTalkSource();
      final presses = <bool>[];
      final subscription = source.presses.listen(presses.add);
      addTearDown(() async {
        await subscription.cancel();
        await source.dispose();
      });

      await source.arm(PushToTalkMouse.back);
      final gesture = await tester.startGesture(
        const Offset(10, 10),
        kind: PointerDeviceKind.mouse,
        buttons: kBackMouseButton,
      );
      await gesture.up();
      await tester.pump();

      expect(presses, [true, false]);
    });
  });

  group('settings', () {
    test('round-trip through JSON', () {
      const state = VoicePrefsState(
        pushToTalk: true,
        pushToTalkKey: 0x56,
        pushToTalkReleaseMs: 400,
      );

      expect(VoicePrefsState.fromJson(state.toJson()), state);
    });

    test('off, with no key, by default', () {
      final state = VoicePrefsState.fromJson(const {});

      expect(state.pushToTalk, isFalse);
      expect(state.pushToTalkKey, 0);
      expect(state.pushToTalkReleaseMs, kDefaultPushToTalkReleaseMs);
    });

    test('switched on without a key is not in force', () {
      const state = VoicePrefsState(pushToTalk: true);

      expect(state.pushToTalkActive, isFalse);
    });

    test('a hand-edited delay or key falls back', () {
      final state = VoicePrefsState.fromJson(const {
        'pushToTalk': true,
        'pushToTalkKey': 99999,
        'pushToTalkReleaseMs': 123,
      });

      expect(state.pushToTalkKey, 0);
      expect(state.pushToTalkReleaseMs, kDefaultPushToTalkReleaseMs);
    });
  });

  test('the sampler can be told about the key outside a call', () async {
    final sampler = AudioLevelSampler(
      readGateSettings: () => const GateSettings(
        enabled: false,
        thresholdDb: -65,
        gainDb: 0,
        pushToTalk: true,
      ),
      onMicLevel: (_) {},
      onAudible: (_) {},
    );
    addTearDown(sampler.dispose);

    // No room, no track: nothing to switch, and nothing to throw.
    sampler.applyPushToTalk();
    expect(const MicLevel.none().pushToTalk, isFalse);
  });
}
