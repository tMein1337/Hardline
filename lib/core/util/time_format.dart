// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Timeline time formatting.
///
/// Hand-rolled rather than pulling in `intl`: the app needs three fixed shapes,
/// and 24-hour time avoids a locale-dependent am/pm.
library;

import '../../l10n/l10n.dart';

List<String> get _months => [
  l10n.january,
  l10n.february,
  l10n.march,
  l10n.april,
  l10n.may,
  l10n.june,
  l10n.july,
  l10n.august,
  l10n.september,
  l10n.october,
  l10n.november,
  l10n.december,
];

String _two(int value) => value.toString().padLeft(2, '0');

/// Whether [formatClockTime] writes `14:03` or `2:03 PM`.
///
/// A global rather than a parameter on every caller: it is one choice for the
/// whole app (Settings › Chat), set by `chatPrefsEffectsProvider`, and the
/// timeline rebuilds when it changes.
bool use24HourClock = true;

/// `14:03`, or `2:03 PM` when [use24HourClock] is off.
String formatClockTime(DateTime time, {bool? twentyFour}) {
  if (twentyFour ?? use24HourClock) {
    return '${_two(time.hour)}:${_two(time.minute)}';
  }
  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  return '$hour:${_two(time.minute)} ${time.hour < 12 ? 'AM' : 'PM'}';
}

final _clockTime = RegExp(r'^(\d{1,2})(?:[:.]?(\d{2}))?\s*(?:(am|pm)|uhr|h)?$');

/// The time of day in [text] as somebody might type it: `22:15`, `22.15`,
/// `2215`, `22`, `9:30 pm`. Null when it is none.
///
/// Without am or pm it is read as 24-hour time. With the 12-hour clock on
/// (see [use24HourClock]) that would turn an evening into a morning, so an
/// hour up to 12 is then taken in the same half of the day as [current].
Duration? parseClockTime(String text, {Duration? current, bool? twentyFour}) {
  final match = _clockTime.firstMatch(
    text.trim().toLowerCase().replaceAll('a.m.', 'am').replaceAll('p.m.', 'pm'),
  );
  if (match == null) return null;
  var hour = int.parse(match[1]!);
  final minute = int.parse(match[2] ?? '0');
  var half = match[3];
  if (half == null &&
      current != null &&
      !(twentyFour ?? use24HourClock) &&
      hour >= 1 &&
      hour <= 12) {
    half = current.inHours < 12 ? 'am' : 'pm';
  }
  if (half != null) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (half == 'pm' ? 12 : 0);
  }
  if (hour > 23 || minute > 59) return null;
  return Duration(hours: hour, minutes: minute);
}

/// `04/08/2026`
String formatShortDate(DateTime date) =>
    '${_two(date.day)}/${_two(date.month)}/${date.year}';

/// `Today at 14:03`, `Yesterday at 14:03`, or `04/08/2026 14:03`.
/// The clock follows [use24HourClock].
String formatMessageTimestamp(DateTime time, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  final clock = formatClockTime(time);

  if (_isSameDay(time, reference)) return l10n.todayClock(clock);
  if (_isSameDay(time, reference.subtract(const Duration(days: 1)))) {
    return l10n.yesterdayClock(clock);
  }
  return '${formatShortDate(time)} $clock';
}

/// `just now`, `4 min ago`, `2 h ago`, `Yesterday`, or `04/08/2026`.
///
/// For lists that answer "how fresh is this" rather than "when exactly was
/// this". Coarse on purpose: to the minute below an hour, to the hour below a
/// day, and a date beyond that, because nobody reads "3 h 47 min ago" as
/// anything more informative than "this afternoon".
String formatRelativeTime(DateTime time, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  final elapsed = reference.difference(time);

  // A clock skewed against the homeserver's can put an event a few seconds in
  // the future. "in 4 seconds" reads as a bug, where "just now" is both true
  // enough and unremarkable.
  if (elapsed.inSeconds < 60) return l10n.justNow;
  if (elapsed.inMinutes < 60) return l10n.inminutesMinAgo(elapsed.inMinutes);
  if (elapsed.inHours < 24) return l10n.inhoursHAgo(elapsed.inHours);
  if (_isSameDay(time, reference.subtract(const Duration(days: 1)))) {
    return l10n.yesterday;
  }
  return formatShortDate(time);
}

/// `Today`, `Yesterday`, or `4 August 2026` — for the date rule between days.
String formatDateSeparator(DateTime date, {DateTime? now}) {
  final reference = now ?? DateTime.now();

  if (_isSameDay(date, reference)) return l10n.today;
  if (_isSameDay(date, reference.subtract(const Duration(days: 1)))) {
    return l10n.yesterday;
  }
  return '${date.day} ${_months[date.month - 1]} ${date.year}';
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
