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
  });

  testWidgets('tries again after a failure, but not for ever', (tester) async {
    works = false;
    toggle();
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 10));
      announcer.check();
    }
    expect(sent, [true, true, true, true]);

    // The next change starts over, retries included.
    toggle();
    await tester.pump(const Duration(seconds: 1));
    expect(sent, hasLength(5));
    works = true;
    await tester.pump(const Duration(seconds: 10));
    expect(sent.sublist(4), [false, false]);
  });

  testWidgets('sends nothing once the call is over', (tester) async {
    toggle();
    announcer.stop();
    await tester.pump(const Duration(seconds: 5));
    expect(sent, isEmpty);
  });
}
