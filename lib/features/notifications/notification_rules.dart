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
import '../../l10n/l10n.dart';
import 'timed_mute.dart';

/// How much of a room reaches this account as a notification.
///
/// Stored on the homeserver as push rules, the way every Matrix client does
/// it, so the choice follows the account to the phone and back: a room rule
/// with no actions for [mentions], an override rule with no actions for
/// [off], neither for [all].
enum RoomNotifyLevel {
  all(PushRuleState.notify),
  mentions(PushRuleState.mentionsOnly),
  off(PushRuleState.dontNotify);

  const RoomNotifyLevel(this.state);

  String get label => switch (this) {
    RoomNotifyLevel.all => l10n.all,
    RoomNotifyLevel.mentions => l10n.mentions,
    RoomNotifyLevel.off => l10n.off,
  };

  String get longLabel => switch (this) {
    RoomNotifyLevel.all => l10n.allMessages,
    RoomNotifyLevel.mentions => l10n.mentionsKeywords,
    RoomNotifyLevel.off => l10n.off,
  };

  /// For a segmented control, where there is room for one word.

  /// For a list, where there is room to say what it means.

  final PushRuleState state;

  static RoomNotifyLevel of(PushRuleState state) =>
      values.firstWhere((level) => level.state == state);

  /// One sentence on what the level means, for under a setting.
  String get detail => switch (this) {
    all => l10n.everyMessageNotifies,
    mentions => l10n.onlyMessagesMentionContain,
    off => l10n.nothingHereNotifiesNot,
  };
}

/// A word that makes any message containing it notify, as a mention does.
///
/// Push rules of kind `content` whose id is the word itself, as Element writes
/// them, so keywords set in either client show up in the other. The ones the
/// server ships (ids starting with a dot) are not keywords.
@immutable
class NotificationKeyword {
  const NotificationKeyword({required this.word, required this.enabled});

  final String word;
  final bool enabled;

  @override
  bool operator ==(Object other) =>
      other is NotificationKeyword &&
      other.word == word &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(word, enabled);
}

/// What a keyword does: notify, with sound, and highlight like a mention.
const List<Object?> kKeywordActions = [
  'notify',
  {'set_tweak': 'sound', 'value': 'default'},
  {'set_tweak': 'highlight'},
];

/// The keywords in [rules], in the order the server keeps them.
List<NotificationKeyword> keywordsOf(PushRuleSet? rules) => [
  for (final rule in rules?.content ?? const <PushRule>[])
    if (!rule.ruleId.startsWith('.'))
      NotificationKeyword(
        word: rule.pattern ?? rule.ruleId,
        enabled: rule.enabled,
      ),
];

/// A keyword as it is stored: trimmed, and with the characters a push rule
/// pattern treats as wildcards taken out, so "*" cannot match everything.
String? normalizeKeyword(String input) {
  final word = input.trim().replaceAll(RegExp(r'[*?\[\]]'), '');
  return word.isEmpty ? null : word;
}

/// The notification level of a room, as the push rules say it is now.
///
/// Recomputed on the sync tick: a change made here, or on another device,
/// comes back as new account data and moves the control by itself.
final roomNotifyLevelProvider = Provider.family<RoomNotifyLevel, String>((
  ref,
  roomId,
) {
  ref.watch(matrixTickProvider);
  final pending = ref.watch(_pendingLevelsProvider)[roomId];
  if (pending != null) return pending;
  final room = roomToShow(ref.watch(clientProvider), roomId);
  if (room == null) return RoomNotifyLevel.all;
  return RoomNotifyLevel.of(room.pushRuleState);
});

/// The account's keywords.
final notificationKeywordsProvider = Provider<List<NotificationKeyword>>((ref) {
  ref.watch(matrixTickProvider);
  return keywordsOf(ref.watch(clientProvider).globalPushRules);
});

/// Levels chosen here whose push rules have not come back down sync yet.
///
/// Without it the control would jump back to the old level for the moment
/// between the request and the sync that carries the new rules, which reads
/// as the click not having worked.
final _pendingLevelsProvider =
    NotifierProvider<_PendingLevels, Map<String, RoomNotifyLevel>>(
      _PendingLevels.new,
    );

class _PendingLevels extends Notifier<Map<String, RoomNotifyLevel>> {
  @override
  Map<String, RoomNotifyLevel> build() => const {};

  void set(String roomId, RoomNotifyLevel? level) {
    final next = {...state};
    if (level == null) {
      next.remove(roomId);
    } else {
      next[roomId] = level;
    }
    state = next;
  }
}

/// Changes the push rules behind room levels and keywords.
class NotificationRules {
  NotificationRules(this._ref);

  final Ref _ref;

  Client get _client => _ref.read(clientProvider);

  /// How long to wait for the sync that carries a change before giving up
  /// on it and showing whatever the rules say.
  static const _syncTimeout = Duration(seconds: 10);

  /// Sets [roomId] to [level]. Throws what the homeserver said if it refused.
  ///
  /// A level picked by hand ends a timed mute of the room for good, so it is
  /// not undone when the mute runs out; [keepTimedMute] is for the timed mute
  /// itself.
  Future<void> setRoomLevel(
    String roomId,
    RoomNotifyLevel level, {
    bool keepTimedMute = false,
  }) async {
    final room = roomToShow(_client, roomId);
    if (room == null) throw StateError(l10n.roomNoLongerHere);
    // The rules it is compared with are from before.
    if (!knowsRooms(_client)) throw StateError(l10n.syncNotReady);
    if (!keepTimedMute) await _ref.read(timedMutesProvider).forget(roomId);
    if (RoomNotifyLevel.of(room.pushRuleState) == level) return;
    final pending = _ref.read(_pendingLevelsProvider.notifier);
    pending.set(roomId, level);
    try {
      await room.setPushRuleState(level.state);
      await _untilSynced(() => room.pushRuleState == level.state);
    } finally {
      pending.set(roomId, null);
    }
  }

  /// Adds [input] as a keyword. False when there is nothing left of it, or
  /// it is a keyword already.
  Future<bool> addKeyword(String input) async {
    final word = normalizeKeyword(input);
    if (word == null) return false;
    final existing = keywordsOf(_client.globalPushRules);
    if (existing.any((k) => k.word.toLowerCase() == word.toLowerCase())) {
      return false;
    }
    await _client.setPushRule(
      PushRuleKind.content,
      word,
      kKeywordActions,
      pattern: word,
    );
    await _untilSynced(
      () => keywordsOf(_client.globalPushRules).any((k) => k.word == word),
    );
    return true;
  }

  Future<void> removeKeyword(String word) async {
    final rule = _ruleFor(word);
    if (rule == null) return;
    await _client.deletePushRule(PushRuleKind.content, rule.ruleId);
    await _untilSynced(() => _ruleFor(word) == null);
  }

  /// Keeps a keyword without letting it notify for a while.
  Future<void> setKeywordEnabled(String word, bool enabled) async {
    final rule = _ruleFor(word);
    if (rule == null || rule.enabled == enabled) return;
    await _client.setPushRuleEnabled(
      PushRuleKind.content,
      rule.ruleId,
      enabled,
    );
    await _untilSynced(() => _ruleFor(word)?.enabled == enabled);
  }

  PushRule? _ruleFor(String word) {
    for (final rule in _client.globalPushRules?.content ?? const <PushRule>[]) {
      if (rule.ruleId.startsWith('.')) continue;
      if ((rule.pattern ?? rule.ruleId) == word) return rule;
    }
    return null;
  }

  /// Waits for the sync that makes [done] true, or until it is clear that
  /// none is coming soon.
  Future<void> _untilSynced(bool Function() done) async {
    if (done()) return;
    try {
      await _client.onSync.stream
          .firstWhere((_) => done())
          .timeout(_syncTimeout);
    } on TimeoutException {
      // The request went through; the rules will arrive with a later sync.
    } on StateError {
      // The stream closed: signed out while waiting.
    }
  }
}

final notificationRulesProvider = Provider<NotificationRules>(
  NotificationRules.new,
);
