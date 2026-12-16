// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/notifications/quiet_hours.dart';
import 'package:hardline/features/notifications/timed_mute.dart';
import 'package:hardline/features/people/own_status.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

// 16 December 2026 is a Wednesday.
const _wed = 3;
const _thu = 4;

void main() {
  group('spans', () {
    const night = QuietHours(
      enabled: true,
      start: Duration(hours: 22),
      end: Duration(hours: 7),
    );

    test('a night span runs from the evening into the next morning', () {
      expect(night.spanStartAt(DateTime(2026, 12, 16, 21, 59)), isNull);
      expect(
        night.spanStartAt(DateTime(2026, 12, 16, 22)),
        DateTime(2026, 12, 16, 22),
      );
      expect(
        night.spanStartAt(DateTime(2026, 12, 17, 6, 59)),
        DateTime(2026, 12, 16, 22),
      );
      expect(night.spanStartAt(DateTime(2026, 12, 17, 7)), isNull);
    });

    test('a span within a day', () {
      final lunch = night.copyWith(
        start: const Duration(hours: 12),
        end: const Duration(hours: 13, minutes: 30),
      );
      expect(lunch.spanStartAt(DateTime(2026, 12, 16, 11, 59)), isNull);
      expect(
        lunch.spanStartAt(DateTime(2026, 12, 16, 13, 29)),
        DateTime(2026, 12, 16, 12),
      );
      expect(lunch.spanStartAt(DateTime(2026, 12, 16, 13, 30)), isNull);
    });

    test('the days are the days a span starts on', () {
      final wednesdays = night.copyWith(days: {_wed});
      expect(wednesdays.spanStartAt(DateTime(2026, 12, 16, 23)), isNotNull);
      // Thursday morning still belongs to Wednesday night.
      expect(wednesdays.spanStartAt(DateTime(2026, 12, 17, 6)), isNotNull);
      expect(wednesdays.spanStartAt(DateTime(2026, 12, 17, 23)), isNull);
      final thursdays = night.copyWith(days: {_thu});
      expect(thursdays.spanStartAt(DateTime(2026, 12, 17, 6)), isNull);
    });

    test('off, empty or zero-length never runs', () {
      final at = DateTime(2026, 12, 16, 23);
      expect(night.copyWith(enabled: false).spanStartAt(at), isNull);
      expect(night.copyWith(days: {}).spanStartAt(at), isNull);
      expect(
        night.copyWith(end: const Duration(hours: 22)).spanStartAt(at),
        isNull,
      );
    });

    test('survives a round trip, and an unreadable value falls back', () {
      final custom = night.copyWith(
        start: const Duration(hours: 23, minutes: 30),
        days: {1, 5},
      );
      expect(QuietHours.fromJson(custom.toJson()), custom);
      expect(
        QuietHours.fromJson({'start': 99999, 'days': 'x'}),
        const QuietHours(),
      );
    });
  });

  group('status', () {
    late ProviderContainer container;
    late DateTime now;

    setUp(() async {
      now = DateTime(2026, 12, 16, 21);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(FakeMatrixClient()),
          clockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(quietHoursProvider.notifier)
          .set(const QuietHours(enabled: true));
    });

    StatusKind kind() => container.read(ownStatusProvider).kind;
    Future<void> setKind(StatusKind kind) => container
        .read(ownStatusProvider.notifier)
        .set(container.read(ownStatusProvider).copyWith(kind: kind));
    Future<void> at(DateTime time) {
      now = time;
      return container.read(quietHoursSwitchProvider).check();
    }

    test('switches to do not disturb and back', () async {
      await setKind(StatusKind.away);
      await at(DateTime(2026, 12, 16, 21, 59));
      expect(kind(), StatusKind.away);
      await at(DateTime(2026, 12, 16, 22));
      expect(kind(), StatusKind.doNotDisturb);
      await at(DateTime(2026, 12, 17, 3));
      expect(kind(), StatusKind.doNotDisturb);
      await at(DateTime(2026, 12, 17, 7));
      expect(kind(), StatusKind.away);
    });

    test('a status picked during the span is kept', () async {
      await at(DateTime(2026, 12, 16, 22));
      expect(kind(), StatusKind.doNotDisturb);
      await setKind(StatusKind.online);
      await at(DateTime(2026, 12, 16, 23));
      expect(kind(), StatusKind.online);
      await at(DateTime(2026, 12, 17, 7));
      expect(kind(), StatusKind.online);
      // The next night takes over again.
      await at(DateTime(2026, 12, 17, 22));
      expect(kind(), StatusKind.doNotDisturb);
    });

    test('appear offline stays offline', () async {
      await setKind(StatusKind.invisible);
      await at(DateTime(2026, 12, 16, 22));
      expect(kind(), StatusKind.invisible);
      await at(DateTime(2026, 12, 17, 7));
      expect(kind(), StatusKind.invisible);
    });

    test('switching quiet hours off mid-span ends it', () async {
      await at(DateTime(2026, 12, 16, 22));
      await container
          .read(quietHoursProvider.notifier)
          .set(const QuietHours(enabled: false));
      await at(DateTime(2026, 12, 16, 22, 5));
      expect(kind(), StatusKind.online);
    });

    test('a span the app slept through is ended at the next start', () async {
      await at(DateTime(2026, 12, 16, 22));
      // Closed overnight, opened at noon.
      await at(DateTime(2026, 12, 17, 12));
      expect(kind(), StatusKind.online);
    });
  });
}
