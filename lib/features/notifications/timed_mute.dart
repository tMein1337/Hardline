// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/plain_sends.dart';
import '../../core/matrix/hardline_client.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../core/util/time_format.dart';
import '../../l10n/l10n.dart';
import 'notification_rules.dart';

/// Room account data that says a room is muted for a while, and what it goes
/// back to afterwards.
///
/// The mute itself is the ordinary push rule for "Off", so it reaches every
/// device on the account, phones included. This record is only the alarm
/// clock: any Hardline signed in to the account puts the old level back once
/// [TimedMute.until] has passed, and if none is running then, the first one
/// to start does it.
const kTimedMuteType = 'org.hardline.timed_mute';

/// The time of day "until tomorrow" ends at.
const kMuteUntilTomorrowHour = 8;

/// Now, as the timed mutes and quiet hours see it. Overridden in tests.
final clockProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// A room muted until a moment, and the level it had before.
@immutable
class TimedMute {
  const TimedMute({required this.until, required this.restore});

  final DateTime until;
  final RoomNotifyLevel restore;

  Map<String, Object?> toJson() => {
    'until': until.millisecondsSinceEpoch,
    'restore': restore.name,
  };

  /// Null for anything that is not a whole record, including the empty
  /// content a finished mute leaves behind (account data cannot be deleted).
  static TimedMute? fromJson(Map<String, Object?>? json) {
    final until = json?['until'];
    final restore = RoomNotifyLevel.values
        .where((level) => level.name == json?['restore'])
        .firstOrNull;
    if (until is! int || restore == null) return null;
    return TimedMute(
      until: DateTime.fromMillisecondsSinceEpoch(until),
      restore: restore,
    );
  }

  static TimedMute? of(Room room) =>
      fromJson(room.roomAccountData[kTimedMuteType]?.content);

  @override
  bool operator ==(Object other) =>
      other is TimedMute && other.until == until && other.restore == restore;

  @override
  int get hashCode => Object.hash(until, restore);
}

/// The lengths offered for muting a room.
enum MuteDuration {
  oneHour,
  eightHours,
  untilTomorrow;

  String get label => switch (this) {
    oneHour => l10n.muteOneHour,
    eightHours => l10n.muteEightHours,
    untilTomorrow => l10n.muteUntilTomorrow,
  };

  /// When a mute started at [now] ends.
  ///
  /// "Until tomorrow" is tomorrow morning; in the small hours, when "tomorrow"
  /// in speech still means the coming morning, it is this morning.
  DateTime endFrom(DateTime now) => switch (this) {
    oneHour => now.add(const Duration(hours: 1)),
    eightHours => now.add(const Duration(hours: 8)),
    untilTomorrow =>
      now.hour < 4
          ? DateTime(now.year, now.month, now.day, kMuteUntilTomorrowHour)
          : DateTime(now.year, now.month, now.day + 1, kMuteUntilTomorrowHour),
  };
}

/// "14:30" today, "tomorrow 08:00", or a date further out.
String formatMuteEnd(DateTime until, DateTime now) {
  final clock = formatClockTime(until);
  // Calendar days, counted in UTC: two local midnights are 23 hours apart on
  // the night the clocks go forward, which would turn "tomorrow" into today.
  final today = DateTime.utc(now.year, now.month, now.day);
  final day = DateTime.utc(until.year, until.month, until.day);
  final days = day.difference(today).inDays;
  if (days <= 0) return clock;
  if (days == 1) return l10n.tomorrowClock(clock);
  return '${formatShortDate(until)} $clock';
}

/// The running timed mute of a room, if any. Follows sync, so a mute set or
/// ended on another device shows up here too.
final timedMuteProvider = Provider.family<TimedMute?, String>((ref, roomId) {
  ref.watch(matrixTickProvider);
  final room = roomToShow(ref.watch(clientProvider), roomId);
  return room == null ? null : TimedMute.of(room);
});

/// Mutes and unmutes rooms for a while.
class TimedMutes {
  TimedMutes(this._ref);

  final Ref _ref;

  Client get _client => _ref.read(clientProvider);
  DateTime _now() => _ref.read(clockProvider)();

  /// Mutes [roomId] for [duration]. Muting again while muted moves the end
  /// and keeps the level from before the first mute.
  Future<void> mute(String roomId, MuteDuration duration) =>
      muteUntil(roomId, duration.endFrom(_now()));

  Future<void> muteUntil(String roomId, DateTime until) async {
    final room = roomToShow(_client, roomId);
    final userId = _client.userID;
    if (room == null || userId == null) throw StateError(l10n.roomNoLongerHere);
    if (!knowsRooms(_client)) throw StateError(l10n.syncNotReady);
    final restore =
        TimedMute.of(room)?.restore ?? RoomNotifyLevel.of(room.pushRuleState);
    // The record first: should the rule change fail, an "Off" that was never
    // set is put back to what it already is, which does nothing.
    await _client.setAccountDataPerRoom(
      userId,
      roomId,
      kTimedMuteType,
      TimedMute(until: until, restore: restore).toJson(),
    );
    await _ref
        .read(notificationRulesProvider)
        .setRoomLevel(roomId, RoomNotifyLevel.off, keepTimedMute: true);
  }

  /// Ends the mute of [roomId] now, whether or not its time is up.
  ///
  /// The old level comes back only if the room is still off: a level chosen
  /// in the meantime, here or in another client, is the newer wish.
  Future<void> unmute(String roomId) async {
    final room = roomToShow(_client, roomId);
    final userId = _client.userID;
    if (room == null || userId == null) return;
    if (!knowsRooms(_client)) throw StateError(l10n.syncNotReady);
    final mute = TimedMute.of(room);
    if (mute == null) return;
    if (RoomNotifyLevel.of(room.pushRuleState) == RoomNotifyLevel.off) {
      await _ref
          .read(notificationRulesProvider)
          .setRoomLevel(roomId, mute.restore, keepTimedMute: true);
    }
    await forget(roomId);
  }

  /// Drops the record without touching the level: somebody picked a level
  /// by hand, which ends the mute on its own terms.
  Future<void> forget(String roomId) async {
    final room = roomToShow(_client, roomId);
    final userId = _client.userID;
    if (room == null || userId == null) return;
    if (room.roomAccountData[kTimedMuteType]?.content.isEmpty ?? true) return;
    await _client.setAccountDataPerRoom(
      userId,
      roomId,
      kTimedMuteType,
      const {},
    );
  }

  /// Ends every mute whose time is up. Returns the next end still ahead.
  Future<DateTime?> sweep() async {
    final now = _now();
    DateTime? next;
    for (final room in [..._client.rooms]) {
      final mute = TimedMute.of(room);
      if (mute == null) continue;
      if (!mute.until.isAfter(now)) {
        try {
          await unmute(room.id);
        } catch (error) {
          // Offline, most likely. The next sweep tries again.
          debugPrint('Could not end the mute of ${room.id}: $error');
        }
      } else if (next == null || mute.until.isBefore(next)) {
        next = mute.until;
      }
    }
    return next;
  }
}

final timedMutesProvider = Provider<TimedMutes>(TimedMutes.new);

/// Ends timed mutes when their time is up.
///
/// Checks on every sync, which also catches a computer that slept through
/// the end, and otherwise wakes at the next end. Kept alive by
/// `BackgroundWorkers`.
final timedMuteDriverProvider = Provider<void>((ref) {
  final client = ref.watch(clientProvider);
  final mutes = ref.watch(timedMutesProvider);
  Timer? timer;
  var running = false;
  var disposed = false;

  Future<void> run() async {
    if (running || disposed || client.userID == null) return;
    running = true;
    try {
      final next = await mutes.sweep();
      timer?.cancel();
      if (next != null && !disposed) {
        final wait = next.difference(ref.read(clockProvider)());
        // At most an hour: a clock changed by hand should not hold it off.
        timer = Timer(
          wait > const Duration(hours: 1) ? const Duration(hours: 1) : wait,
          () => unawaited(run()),
        );
      }
    } finally {
      running = false;
    }
  }

  final syncs = client.onSync.stream.listen((_) => unawaited(run()));
  unawaited(run());
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
    unawaited(syncs.cancel());
  });
});
