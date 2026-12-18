// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/notifications/notification_rules.dart';
import 'package:hardline/features/notifications/timed_mute.dart';
import 'package:matrix/matrix.dart' hide Visibility;

import '../support/fake_matrix.dart';

const _room = '!room:example.org';

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;
  late TimedMutes mutes;
  late DateTime now;

  setUp(() {
    now = DateTime(2026, 12, 16, 14, 0);
    client = FakeMatrixClient();
    client.addRoom(_room, name: 'Lobby');
    container = ProviderContainer(
      overrides: [
        clientProvider.overrideWithValue(client),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    mutes = container.read(timedMutesProvider);
  });

  Room room() => client.getRoomById(_room)!;
  RoomNotifyLevel level() => RoomNotifyLevel.of(room().pushRuleState);
  TimedMute? record() => TimedMute.of(room());

  group('ends', () {
    test('one and eight hours count from now', () {
      expect(MuteDuration.oneHour.endFrom(now), DateTime(2026, 12, 16, 15, 0));
      expect(
        MuteDuration.eightHours.endFrom(now),
        DateTime(2026, 12, 16, 22, 0),
      );
    });

    test('until tomorrow is tomorrow morning', () {
      expect(
        MuteDuration.untilTomorrow.endFrom(now),
        DateTime(2026, 12, 17, kMuteUntilTomorrowHour),
      );
      // Also across the end of a month.
      expect(
        MuteDuration.untilTomorrow.endFrom(DateTime(2026, 12, 31, 20)),
        DateTime(2027, 1, 1, kMuteUntilTomorrowHour),
      );
    });

    test('in the small hours, tomorrow is this morning', () {
      expect(
        MuteDuration.untilTomorrow.endFrom(DateTime(2026, 12, 17, 1, 30)),
        DateTime(2026, 12, 17, kMuteUntilTomorrowHour),
      );
    });

    test('the end reads as a time, tomorrow, or a date', () {
      expect(formatMuteEnd(DateTime(2026, 12, 16, 15, 5), now), '15:05');
      expect(formatMuteEnd(DateTime(2026, 12, 17, 8), now), 'tomorrow 08:00');
      expect(formatMuteEnd(DateTime(2026, 12, 19, 8), now), '19/12/2026 08:00');
    });

    test('tomorrow stays tomorrow on the night the clocks go forward', () {
      // Only 23 hours apart in a European time zone (run with
      // TZ=Europe/Berlin to see it); a plain calendar step everywhere else.
      expect(
        formatMuteEnd(DateTime(2027, 3, 29, 8), DateTime(2027, 3, 28, 22)),
        'tomorrow 08:00',
      );
    });
  });

  group('muting', () {
    test('turns the room off and notes when and what to go back to', () async {
      await rules(container).setRoomLevel(_room, RoomNotifyLevel.mentions);
      await mutes.mute(_room, MuteDuration.oneHour);
      expect(level(), RoomNotifyLevel.off);
      expect(
        record(),
        TimedMute(
          until: DateTime(2026, 12, 16, 15, 0),
          restore: RoomNotifyLevel.mentions,
        ),
      );
    });

    test('muting again moves the end and keeps the old level', () async {
      await mutes.mute(_room, MuteDuration.oneHour);
      await mutes.mute(_room, MuteDuration.eightHours);
      expect(record()!.restore, RoomNotifyLevel.all);
      expect(record()!.until, DateTime(2026, 12, 16, 22, 0));
    });

    test('unmuting puts the old level back and drops the note', () async {
      await mutes.mute(_room, MuteDuration.oneHour);
      await mutes.unmute(_room);
      expect(level(), RoomNotifyLevel.all);
      expect(record(), isNull);
    });

    test('a level picked by hand ends the mute for good', () async {
      await mutes.mute(_room, MuteDuration.oneHour);
      await rules(container).setRoomLevel(_room, RoomNotifyLevel.mentions);
      expect(record(), isNull);
      now = now.add(const Duration(hours: 2));
      await mutes.sweep();
      expect(level(), RoomNotifyLevel.mentions);
    });

    test('picking "Off" by hand while muted keeps it off', () async {
      await mutes.mute(_room, MuteDuration.oneHour);
      await rules(container).setRoomLevel(_room, RoomNotifyLevel.off);
      expect(record(), isNull);
      now = now.add(const Duration(hours: 2));
      await mutes.sweep();
      expect(level(), RoomNotifyLevel.off);
    });
  });

  group('sweep', () {
    test('leaves a mute alone until its time, and names the end', () async {
      await mutes.mute(_room, MuteDuration.oneHour);
      now = now.add(const Duration(minutes: 59));
      expect(await mutes.sweep(), DateTime(2026, 12, 16, 15, 0));
      expect(level(), RoomNotifyLevel.off);
    });

    test('ends a mute whose time is up', () async {
      await mutes.mute(_room, MuteDuration.oneHour);
      now = now.add(const Duration(hours: 1));
      expect(await mutes.sweep(), isNull);
      expect(level(), RoomNotifyLevel.all);
      expect(record(), isNull);
    });

    test('a room turned back on elsewhere is not touched', () async {
      await mutes.mute(_room, MuteDuration.oneHour);
      // Another client picks "Mentions" without knowing of the mute.
      await client.setRoomPushRule(RoomNotifyLevel.mentions);
      now = now.add(const Duration(hours: 1));
      await mutes.sweep();
      expect(level(), RoomNotifyLevel.mentions);
      expect(record(), isNull);
    });
  });
}

NotificationRules rules(ProviderContainer container) =>
    container.read(notificationRulesProvider);

extension on FakeMatrixClient {
  /// The room's rules changed by another client: straight to the server.
  Future<void> setRoomPushRule(RoomNotifyLevel level) =>
      getRoomById(_room)!.setPushRuleState(level.state);
}
