// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/util/time_format.dart';

void main() {
  final now = DateTime(2026, 8, 11, 14, 30);

  String ago(Duration elapsed) =>
      formatRelativeTime(now.subtract(elapsed), now: now);

  group('formatRelativeTime', () {
    test('anything under a minute is "just now"', () {
      expect(ago(Duration.zero), 'just now');
      expect(ago(const Duration(seconds: 59)), 'just now');
    });

    // Clocks skewed against the homeserver's put events a few seconds in the
    // future. "in 4 seconds" reads as a bug; "just now" is true enough.
    test('a timestamp in the future is "just now" rather than negative', () {
      expect(ago(const Duration(seconds: -20)), 'just now');
    });

    test('minutes below an hour', () {
      expect(ago(const Duration(minutes: 1)), '1 min ago');
      expect(ago(const Duration(minutes: 59)), '59 min ago');
    });

    test('hours below a day', () {
      expect(ago(const Duration(hours: 1)), '1 h ago');
      expect(ago(const Duration(hours: 23)), '23 h ago');
    });

    test('the previous calendar day is "Yesterday", translated', () {
      expect(ago(const Duration(hours: 25)), 'Yesterday');
    });

    test('anything older is a date', () {
      expect(ago(const Duration(days: 4)), '07/08/2026');
    });

    // A message at 23:50 read at 00:10 is 20 minutes old and yesterday's. The
    // elapsed time wins, because "yesterday" for something 20 minutes ago
    // reads as much staler than it is.
    test('elapsed time outranks the calendar boundary', () {
      final justAfterMidnight = DateTime(2026, 8, 11, 0, 10);
      final lateLastNight = DateTime(2026, 8, 10, 23, 50);

      expect(
        formatRelativeTime(lateLastNight, now: justAfterMidnight),
        '20 min ago',
      );
    });
  });

  group('formatClockTime', () {
    test('24-hour by default', () {
      expect(formatClockTime(DateTime(2026, 8, 4, 14, 3)), '14:03');
    });

    test('12-hour on request, with noon and midnight as 12', () {
      String twelve(int h, int m) =>
          formatClockTime(DateTime(2026, 8, 4, h, m), twentyFour: false);
      expect(twelve(14, 3), '2:03 PM');
      expect(twelve(0, 5), '12:05 AM');
      expect(twelve(12, 0), '12:00 PM');
      expect(twelve(9, 30), '9:30 AM');
    });
  });

  test('parseClockTime reads a time the way people type it', () {
    Duration at(int h, [int m = 0]) => Duration(hours: h, minutes: m);
    expect(parseClockTime('22:15'), at(22, 15));
    expect(parseClockTime(' 22.15 '), at(22, 15));
    expect(parseClockTime('2215'), at(22, 15));
    expect(parseClockTime('930'), at(9, 30));
    expect(parseClockTime('7'), at(7));
    expect(parseClockTime('22 Uhr'), at(22));
    expect(parseClockTime('9:30 PM'), at(21, 30));
    expect(parseClockTime('12 a.m.'), at(0));
    expect(parseClockTime('12pm'), at(12));
    // On the 12-hour clock a bare hour stays in its half of the day.
    Duration? near(String text, Duration current) =>
        parseClockTime(text, current: current, twentyFour: false);
    expect(near('10:30', at(22)), at(22, 30));
    expect(near('10:30', at(7)), at(10, 30));
    expect(near('12', at(7)), at(0));
    expect(near('10:30 am', at(22)), at(10, 30));
    expect(near('22:30', at(7)), at(22, 30));
    expect(
      parseClockTime('10:30', current: at(22), twentyFour: true),
      at(10, 30),
    );
    for (final wrong in ['', 'ab', '24:00', '12:60', '13 pm', '0 am', '1:5']) {
      expect(parseClockTime(wrong), isNull, reason: wrong);
    }
  });
}
