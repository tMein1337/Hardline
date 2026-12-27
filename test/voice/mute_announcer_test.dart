// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/mute_announcer.dart';

void main() {
  late bool muted;
  late List<bool> sent;
  late bool works;
  late MuteAnnouncer announcer;

  setUp(() {
    muted = false;
    works = true;
    sent = [];
    announcer = MuteAnnouncer(
      current: () => muted,
      publish: () {
        sent.add(announcer.sending());
        works ? announcer.succeeded() : announcer.failed();
      },
    )..sending();
  });

  tearDown(() => announcer.stop());

  void toggle() {
    muted = !muted;
    announcer.check();
  }

  testWidgets('sends a change after a moment, once', (tester) async {
    toggle();
    announcer.check();
    expect(sent, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    announcer.check();
    await tester.pump(const Duration(seconds: 5));
    expect(sent, [true]);
    announcer.stop();
  });

  testWidgets('switching back in time sends nothing', (tester) async {
    toggle();
    toggle();
    await tester.pump(const Duration(seconds: 5));
    expect(sent, isEmpty);
  });

  testWidgets('a membership sent for another reason carries it', (
    tester,
  ) async {
    toggle();
    expect(announcer.sending(), isTrue);
    await tester.pump(const Duration(seconds: 5));
    expect(sent, isEmpty);
    announcer.stop();
  });

  testWidgets('repeats a failed write until it arrives', (tester) async {
    works = false;
    toggle();
    await tester.pump(const Duration(seconds: 1));
    // After 10, 20 and 40 seconds.
    for (final (wait, count) in [(9, 1), (1, 2), (19, 2), (1, 3), (40, 4)]) {
      await tester.pump(Duration(seconds: wait));
      announcer.check();
      expect(sent, hasLength(count));
    }

    works = true;
    await tester.pump(const Duration(minutes: 5));
    await tester.pump(const Duration(minutes: 30));
    expect(sent, [true, true, true, true, true]);
  });

  testWidgets('a change does not wait for a retry', (tester) async {
    works = false;
    toggle();
    await tester.pump(const Duration(seconds: 1));
    works = true;
    toggle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(minutes: 30));
    expect(sent, [true, false]);
  });

  testWidgets('a refused write is not repeated', (tester) async {
    toggle();
    announcer
      ..sending()
      ..failed(forGood: true);
    await tester.pump(const Duration(minutes: 30));
    expect(sent, isEmpty);
  });

  testWidgets('switching without pause leaves room for other events', (
    tester,
  ) async {
    for (var i = 0; i < 30; i++) {
      toggle();
      await tester.pump(const Duration(seconds: 2));
    }
    expect(sent.length, lessThanOrEqualTo(6));

    // The last state still arrives.
    toggle();
    await tester.pump(const Duration(minutes: 1));
    expect(sent.last, muted);
    announcer.stop();
  });

  testWidgets('a change waits out a pause the server asked for', (
    tester,
  ) async {
    toggle();
    announcer
      ..sending()
      ..failed(pause: const Duration(seconds: 25));
    toggle();
    await tester.pump(const Duration(seconds: 24));
    expect(sent, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [false]);
    await tester.pump(const Duration(minutes: 5));
    expect(sent, [false]);
  });

  testWidgets('sends nothing once the call is over', (tester) async {
    toggle();
    announcer.stop();
    await tester.pump(const Duration(seconds: 5));
    expect(sent, isEmpty);
  });
}
