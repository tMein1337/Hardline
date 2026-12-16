// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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
