// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/providers/login_state_provider.dart';
import '../people/own_status.dart';
import 'timed_mute.dart';

/// Per computer, like the other notification switches: quiet hours are about
/// when somebody sits at this machine, not about an account.
const _prefsKey = 'quiet_hours_v1';

/// A weekly time span during which Hardline switches to "Do not disturb".
@immutable
class QuietHours {
  const QuietHours({
    this.enabled = false,
    this.start = const Duration(hours: 22),
    this.end = const Duration(hours: 7),
    this.days = const {1, 2, 3, 4, 5, 6, 7},
  });

  final bool enabled;

  /// Time of day it starts, from midnight.
  final Duration start;

  /// Time of day it ends. Earlier than [start] means the next morning.
  final Duration end;

  /// The days it starts on, as [DateTime.weekday] (1 = Monday). A span from
  /// 22:00 to 07:00 set for Friday runs into Saturday morning.
  final Set<int> days;

  factory QuietHours.fromJson(Map<String, Object?> json) {
    Duration minutes(Object? value, Duration fallback) =>
        value is int && value >= 0 && value < 24 * 60
        ? Duration(minutes: value)
        : fallback;
    final days = json['days'];
    return QuietHours(
      enabled: json['enabled'] == true,
      start: minutes(json['start'], const Duration(hours: 22)),
      end: minutes(json['end'], const Duration(hours: 7)),
      days: days is List
          ? {
              for (final day in days)
                if (day is int && day >= 1 && day <= 7) day,
            }
          : const {1, 2, 3, 4, 5, 6, 7},
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'start': start.inMinutes,
    'end': end.inMinutes,
    'days': (days.toList()..sort()),
  };

  QuietHours copyWith({
    bool? enabled,
    Duration? start,
    Duration? end,
    Set<int>? days,
  }) => QuietHours(
    enabled: enabled ?? this.enabled,
    start: start ?? this.start,
    end: end ?? this.end,
    days: days ?? this.days,
  );

  /// When the span running at [now] began, or null outside one.
  ///
  /// The start is what tells one night from the next: a status chosen by hand
  /// during a span holds until that span is over.
  DateTime? spanStartAt(DateTime now) {
    if (!enabled || start == end || days.isEmpty) return null;
    // A span that started yesterday evening may still be running.
    for (final back in const [0, 1]) {
      final day = DateTime(now.year, now.month, now.day - back);
      if (!days.contains(day.weekday)) continue;
      final from = _at(day, start);
      final to = _at(end > start ? day : _nextDay(day), end);
      if (!now.isBefore(from) && now.isBefore(to)) return from;
    }
    return null;
  }

  static DateTime _nextDay(DateTime day) =>
      DateTime(day.year, day.month, day.day + 1);

  static DateTime _at(DateTime day, Duration time) =>
      DateTime(day.year, day.month, day.day, time.inHours, time.inMinutes % 60);

  @override
  bool operator ==(Object other) =>
      other is QuietHours &&
      other.enabled == enabled &&
      other.start == start &&
      other.end == end &&
      setEquals(other.days, days);

  @override
  int get hashCode =>
      Object.hash(enabled, start, end, Object.hashAllUnordered(days));
}

class QuietHoursController extends Notifier<QuietHours> {
  @override
  QuietHours build() {
    final raw = ref.watch(prefsProvider).getString(_prefsKey);
    if (raw == null) return const QuietHours();
    try {
      return QuietHours.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (error) {
      debugPrint('Ignoring unreadable quiet hours: $error');
      return const QuietHours();
    }
  }

  Future<void> set(QuietHours next) async {
    state = next;
    await ref
        .read(prefsProvider)
        .setString(_prefsKey, jsonEncode(next.toJson()));
  }
}

final quietHoursProvider = NotifierProvider<QuietHoursController, QuietHours>(
  QuietHoursController.new,
);

/// What the driver switched, per account, so it can switch it back.
String _claimKeyFor(String userId) => 'quiet_hours_claim_v1:$userId';

/// Turns "Do not disturb" on when quiet hours begin and back off when they
/// end.
///
/// Only from "Online" or "Away": "Appear offline" stays as it is, since "Do
/// not disturb" would show the account as away. Notifications stay quiet then
/// all the same (see `shouldNotify`). At the end the old status comes back
/// only if it is still "Do not disturb"; a status chosen by hand during the
/// span is kept, and the span does not take it over again.
class QuietHoursSwitch {
  QuietHoursSwitch(this._ref);

  final Ref _ref;
  bool _running = false;

  /// Brings the status in line with the schedule as it stands now.
  Future<void> check() async {
    final userId = _ref.read(clientProvider).userID;
    if (_running || userId == null) return;
    _running = true;
    try {
      await _check(_claimKeyFor(userId));
    } finally {
      _running = false;
    }
  }

  Future<void> _check(String key) async {
    final prefs = _ref.read(prefsProvider);
    final now = _ref.read(clockProvider)();
    final spanStart = _ref.read(quietHoursProvider).spanStartAt(now);
    final status = _ref.read(ownStatusProvider.notifier);
    final current = _ref.read(ownStatusProvider);
    final claim = _Claim.read(prefs.getString(key));

    if (spanStart == null) {
      if (claim == null) return;
      await prefs.remove(key);
      if (claim.previous != null && current.kind == StatusKind.doNotDisturb) {
        await status.set(current.copyWith(kind: claim.previous));
      }
      return;
    }

    if (claim != null && claim.span == spanStart) {
      // Already handled. If somebody has since chosen another status, let it
      // be, and do not put the old one back at the end either.
      if (claim.previous != null && current.kind != StatusKind.doNotDisturb) {
        await prefs.setString(key, _Claim(spanStart, null).encode());
      }
      return;
    }

    final switchable =
        current.kind == StatusKind.online || current.kind == StatusKind.away;
    await prefs.setString(
      key,
      _Claim(spanStart, switchable ? current.kind : null).encode(),
    );
    if (switchable) {
      await status.set(current.copyWith(kind: StatusKind.doNotDisturb));
    }
  }
}

final quietHoursSwitchProvider = Provider<QuietHoursSwitch>(
  QuietHoursSwitch.new,
);

/// Runs [QuietHoursSwitch] every half minute and whenever the schedule
/// changes. Kept alive by `BackgroundWorkers`.
final quietHoursDriverProvider = Provider<void>((ref) {
  ref.watch(loginStateProvider);
  ref.watch(clientProvider);
  final quiet = ref.watch(quietHoursSwitchProvider);
  ref.listen(quietHoursProvider, (_, _) => unawaited(quiet.check()));
  final timer = Timer.periodic(
    const Duration(seconds: 30),
    (_) => unawaited(quiet.check()),
  );
  ref.onDispose(timer.cancel);
  unawaited(quiet.check());
});

/// Whether quiet hours are running now, for the notifications.
bool quietHoursActive(Ref ref) =>
    ref.read(quietHoursProvider).spanStartAt(ref.read(clockProvider)()) != null;

@immutable
class _Claim {
  const _Claim(this.span, this.previous);

  /// The start of the span this is about.
  final DateTime span;

  /// The status to go back to, or null to leave the status alone.
  final StatusKind? previous;

  String encode() => jsonEncode({
    'span': span.millisecondsSinceEpoch,
    'previous': previous?.name,
  });

  static _Claim? read(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final span = json['span'];
      if (span is! int) return null;
      return _Claim(
        DateTime.fromMillisecondsSinceEpoch(span),
        StatusKind.values.where((k) => k.name == json['previous']).firstOrNull,
      );
    } catch (_) {
      return null;
    }
  }
}
