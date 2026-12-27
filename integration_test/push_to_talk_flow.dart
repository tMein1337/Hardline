// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/hotkeys/hotkey.dart';
import 'package:hardline/features/overlay/overlay_channel.dart';
import 'package:hardline/features/voice/push_to_talk.dart';
import 'package:hardline/features/voice/push_to_talk_provider.dart';
import 'package:integration_test/integration_test.dart';

import 'support/fakes.dart';
import 'support/win32.dart';

// Keys no keyboard in front of anybody has, so nothing else on the machine
// reacts to them and nothing the tester does can be mistaken for them.
const _f24 = 0x87;
const _f23 = 0x86;

/// The runner's raw-input watch, asked of Windows rather than of Dart.
///
/// A widget test can only feed the latch by hand. What it cannot show is the
/// part in `windows/runner/overlay_bridge.cpp`: that a key pressed anywhere on
/// the machine reaches the message window as `WM_INPUT`, that only the chosen
/// key is reported, and that disarming really stops the watch.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  requireOwnDesktop();

  late OverlayChannel channel;
  late List<bool> presses;
  StreamSubscription<bool>? subscription;

  setUp(() {
    channel = OverlayChannel();
    presses = [];
    subscription = channel.pushToTalk.listen(presses.add);
  });

  tearDown(() async {
    // Whatever happened, the process must not go on watching the keyboard.
    await channel.setPushToTalkKey(0);
    await subscription?.cancel();
    await channel.dispose();
  });

  testWidgets('the chosen key is reported going down and coming up', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    expect(await channel.setPushToTalkKey(_f24), isTrue);

    keyDown(_f24);
    await pumpUntil(
      tester,
      () => presses.isNotEmpty,
      reason: 'the press to arrive through raw input',
    );
    expect(presses, [true]);

    keyUp(_f24);
    await pumpUntil(
      tester,
      () => presses.length == 2,
      reason: 'the release to arrive',
    );
    expect(presses, [true, false]);
  });

  testWidgets('other keys are never reported', (tester) async {
    await tester.pumpWidget(const SizedBox());
    expect(await channel.setPushToTalkKey(_f24), isTrue);

    keyDown(_f23);
    keyUp(_f23);
    // A marker after it: once the chosen key has arrived, anything about F23
    // would have arrived before it.
    keyDown(_f24);
    keyUp(_f24);
    await pumpUntil(
      tester,
      () => presses.length == 2,
      reason: 'the marker key to arrive',
    );

    expect(presses, [true, false]);
  });

  testWidgets('disarmed, nothing is watched', (tester) async {
    await tester.pumpWidget(const SizedBox());
    expect(await channel.setPushToTalkKey(_f24), isTrue);
    expect(await channel.setPushToTalkKey(0), isTrue);

    keyDown(_f24);
    keyUp(_f24);
    await tester.pump(const Duration(milliseconds: 500));

    expect(presses, isEmpty);
  });

  // Hotkeys on mouse buttons ride on the same raw input: `RegisterHotKey`
  // takes no mouse button.
  testWidgets('a watched mouse button is reported, until it is not', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    final clicks = <Hotkey>[];
    final listening = channel.mouseButtons.listen(clicks.add);
    addTearDown(() async {
      await channel.watchMouseButtons(const {});
      await listening.cancel();
    });
    final window = appWindow.clientArea;

    expect(await channel.watchMouseButtons({PushToTalkMouse.back}), isTrue);
    // Push to talk coming and going must not take the mouse away with it.
    expect(await channel.setPushToTalkKey(PushToTalkMouse.middle), isTrue);
    expect(await channel.setPushToTalkKey(0), isTrue);

    clickMouseButton4(window);
    await pumpUntil(
      tester,
      () => clicks.length == 1,
      reason: 'the click to arrive through raw input',
    );
    expect(clicks.single, const Hotkey(modifiers: 0, key: 0x05));

    expect(await channel.watchMouseButtons(const {}), isTrue);
    clickMouseButton4(window);
    await tester.pump(const Duration(milliseconds: 500));
    expect(clicks, hasLength(1));
  });

  testWidgets('through the binder, the key opens and shuts the latch', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    final latch = PushToTalkLatch(releaseDelay: () => Duration.zero);
    final binder = PushToTalkBinder(
      source: ChannelPushToTalkSource(channel),
      latch: latch,
    );
    addTearDown(() async {
      await binder.dispose();
      latch.dispose();
    });

    binder.apply(enabled: true, key: _f24, inCall: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(binder.failed.value, isFalse);

    keyDown(_f24);
    await pumpUntil(tester, () => latch.value, reason: 'the latch to open');
    keyUp(_f24);
    await pumpUntil(tester, () => !latch.value, reason: 'the latch to shut');
  });
}
