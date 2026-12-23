// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sync_items.dart';
import 'sync_merge.dart';

const _statePrefix = 'settings_sync_v1';

/// Whose settings this computer's appearance, chat, calls and hotkeys
/// follow. They are shared by every account here, so only one can lead.
const _ownerKey = 'settings_sync_owner_v1';

/// The shared settings a browser had before it followed an account.
const _beforeKey = 'settings_sync_before_v1';

/// What sync switched push-to-talk to while no call was on, when nobody may
/// have been there to read about it: said again in the next call.
const _voicePrefix = 'settings_sync_voice_v1';

bool? readVoiceUnseen(SharedPreferences prefs, String userId) =>
    prefs.getBool('$_voicePrefix:$userId');

Future<void> writeVoiceUnseen(
  SharedPreferences prefs,
  String userId,
  bool? waitsForKey,
) async {
  final key = '$_voicePrefix:$userId';
  if (prefs.getBool(key) == waitsForKey) return;
  waitsForKey == null
      ? await prefs.remove(key)
      : await prefs.setBool(key, waitsForKey);
}

/// What this computer remembers about syncing one account's settings.
@immutable
class StoredSync {
  const StoredSync({
    required this.on,
    this.groups = const {},
    this.known = const {},
    this.seenDeletion,
    this.leads = false,
    this.taken = const {},
    this.deletedElsewhere = false,
    this.pending = const {},
    this.key,
    this.askAgain = false,
    this.undecided = false,
  });

  /// False also stands for "asked, and answered no".
  final bool on;

  /// Kept while sync is off, for when it is switched on again.
  final Set<SyncGroup> groups;
  final Map<SyncGroup, Map<String, KnownItem>> known;

  /// The last deletion of the synced copy this computer knows about. One it
  /// does not know switches its sync off.
  final String? seenDeletion;

  /// Whether the settings all accounts here share follow this account.
  final bool leads;

  /// The groups that followed it so far, sync still on or not: what a
  /// browser has to forget with the account.
  final Set<SyncGroup> taken;

  /// Off because the copy was deleted on another computer, not by a choice
  /// made here.
  final bool deletedElsewhere;

  /// Where something was changed here that the copy does not have yet.
  final Set<SyncGroup> pending;

  /// The id of the key the copy was made with when last compared.
  final String? key;

  /// Off although nobody here said so: the copy was deleted elsewhere, or the
  /// account's keys were made anew and another computer was first with them.
  /// Whether to use a copy made since is a question again.
  final bool askAgain;

  /// Only what to sync was chosen so far, not whether to.
  final bool undecided;

  StoredSync copyWith({
    bool? on,
    Set<SyncGroup>? groups,
    Map<SyncGroup, Map<String, KnownItem>>? known,
    bool? leads,
    Set<SyncGroup>? taken,
    Set<SyncGroup>? pending,
    String? key,
    bool asked = false,
  }) => StoredSync(
    on: on ?? this.on,
    groups: groups ?? this.groups,
    known: known ?? this.known,
    seenDeletion: seenDeletion,
    leads: leads ?? this.leads,
    taken: taken ?? this.taken,
    deletedElsewhere: deletedElsewhere,
    pending: pending ?? this.pending,
    key: key ?? this.key,
    askAgain: !asked && askAgain,
    undecided: !asked && undecided,
  );

  /// As it is with [group] switched off. What is known about it is forgotten:
  /// joining in again starts from the copy.
  StoredSync without(SyncGroup group) => copyWith(
    groups: groups.difference({group}),
    known: {...known}..remove(group),
    pending: pending.difference({group}),
  );

  /// Null when nothing was ever chosen for [userId] here.
  static StoredSync? read(SharedPreferences prefs, String userId) {
    final raw = prefs.getString('$_statePrefix:$userId');
    return raw == null ? null : _parse(raw);
  }

  static StoredSync _parse(String raw) {
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      Set<SyncGroup> groups(Object? names) => {
        for (final group in SyncGroup.values)
          if (names is List && names.contains(group.name)) group,
      };
      final known = json['known'];
      return StoredSync(
        on: json['on'] == true,
        groups: groups(json['groups']),
        known: {
          for (final group in SyncGroup.values)
            if (known is Map)
              if (known[group.name] case final Map<String, Object?> items)
                group: {
                  for (final MapEntry(:key, :value) in items.entries)
                    if (value case [
                      final String print,
                      final int time,
                      ...final rest,
                    ])
                      key: KnownItem(print, time, rest.firstOrNull as String?),
                },
        },
        seenDeletion: json['deletion'] as String?,
        leads: json['leads'] == true,
        taken: groups(json['taken']),
        deletedElsewhere: json['deletedElsewhere'] == true,
        pending: groups(json['pending']),
        key: json['key'] as String?,
        askAgain: json['askAgain'] == true,
        undecided: json['undecided'] == true,
      );
    } catch (error) {
      debugPrint('Ignoring unreadable sync state: $error');
      return StoredSync(on: false, groups: SyncGroup.defaults);
    }
  }

  Future<void> save(SharedPreferences prefs, String userId) => prefs.setString(
    '$_statePrefix:$userId',
    jsonEncode({
      'on': on,
      'groups': [for (final group in groups) group.name],
      'known': {
        for (final MapEntry(:key, :value) in known.entries)
          key.name: {
            for (final item in value.entries)
              item.key: [item.value.print, item.value.time, ?item.value.from],
          },
      },
      'deletion': ?seenDeletion,
      'key': ?key,
      if (askAgain) 'askAgain': true,
      if (undecided) 'undecided': true,
      if (leads) 'leads': true,
      if (deletedElsewhere) 'deletedElsewhere': true,
      if (pending.isNotEmpty)
        'pending': [for (final group in pending) group.name],
      if (taken.isNotEmpty) 'taken': [for (final group in taken) group.name],
    }),
  );
}

String? readSyncOwner(SharedPreferences prefs) => prefs.getString(_ownerKey);

Future<void> writeSyncOwner(SharedPreferences prefs, String? userId) =>
    userId == null
    ? prefs.remove(_ownerKey)
    : prefs.setString(_ownerKey, userId);

/// Lets this computer's shared settings follow [userId] from now on. An
/// account they followed before goes on with [SyncGroup.people] alone, and
/// does not take the lead back by itself.
///
/// Returns the groups that followed any of them so far, which are now for
/// [userId] to answer for: [StoredSync.taken].
Future<Set<SyncGroup>> takeSyncLead(
  SharedPreferences prefs,
  String userId,
) async {
  final taken = _followed(prefs);
  await writeSyncOwner(prefs, userId);
  for (final key in _stateKeys(prefs).toList()) {
    final other = key.substring(_statePrefix.length + 1);
    final stored = StoredSync.read(prefs, other);
    if (other == userId || stored == null) continue;
    await stored
        .copyWith(
          leads: false,
          taken: const {},
          known: {SyncGroup.people: ?stored.known[SyncGroup.people]},
          pending: stored.pending.intersection({SyncGroup.people}),
        )
        .save(prefs, other);
  }
  return taken;
}

/// Whether other accounts that sync here would be left with
/// [SyncGroup.people] if [userId] stopped: the shared settings follow it.
bool leadsOthers(SharedPreferences prefs, String userId) =>
    readSyncOwner(prefs) == userId &&
    (StoredSync.read(prefs, userId)?.on ?? false) &&
    _stateKeys(prefs).any((key) {
      final other = key.substring(_statePrefix.length + 1);
      return other != userId && (StoredSync.read(prefs, other)?.on ?? false);
    });

Set<SyncGroup> _followed(SharedPreferences prefs) => {
  for (final key in _stateKeys(prefs))
    ...?StoredSync.read(prefs, key.substring(_statePrefix.length + 1))?.taken,
};

Iterable<String> _stateKeys(SharedPreferences prefs) =>
    prefs.getKeys().where((key) => key.startsWith('$_statePrefix:'));

/// Everything stored about syncing here, for [restoreSyncMemory].
Map<String, Object?> readSyncMemory(SharedPreferences prefs) => {
  _ownerKey: prefs.get(_ownerKey),
  for (final key in _stateKeys(prefs)) key: prefs.get(key),
};

/// Puts [memory] back. Of other accounts than [userId] that is only what
/// [takeSyncLead] took from them, and nothing if they have signed out or
/// stopped syncing since. With their settings gone, what was known about them
/// would make it look as if somebody had removed every one.
void restoreSyncMemory(
  SharedPreferences prefs,
  Map<String, Object?> memory,
  String userId,
) {
  final mine = '$_statePrefix:$userId';
  writePref(prefs, mine, memory[mine]);
  // Not to be led by an account that stopped since.
  final gone = <String>{};
  for (final MapEntry(:key, :value) in memory.entries) {
    if (key == _ownerKey || key == mine || value is! String) continue;
    final other = key.substring(_statePrefix.length + 1);
    final before = StoredSync._parse(value);
    final now = StoredSync.read(prefs, other);
    if (now == null || before.on && !now.on) gone.add(other);
    if (now == null || before.on != now.on) continue;
    bool shared(SyncGroup group) =>
        group != SyncGroup.people && now.groups.contains(group);
    now
        .copyWith(
          leads: before.leads,
          taken: before.taken,
          known: {
            ...now.known,
            for (final MapEntry(:key, :value) in before.known.entries)
              if (shared(key)) key: value,
          },
          pending: {...now.pending, ...before.pending.where(shared)},
        )
        .save(prefs, other);
  }
  final owner = memory[_ownerKey];
  writePref(prefs, _ownerKey, gone.contains(owner) ? null : owner);
}

/// Keeps what the shared settings in [groups] are now, for [forgetSync] to
/// put back. A group that already follows an account has nothing of its own:
/// what was kept before that stays.
Future<void> keepSettingsBefore(
  SharedPreferences prefs,
  Set<SyncGroup> groups,
  String userId,
) async {
  final followed = _followed(prefs);
  final kept = _settingsBefore(prefs);
  await prefs.setString(
    _beforeKey,
    jsonEncode({
      ...kept,
      for (final group in groups)
        if (!followed.contains(group) || !kept.containsKey(group.name))
          group.name: sharedSettings(prefs, group, userId),
    }),
  );
}

Map<String, Object?> _settingsBefore(SharedPreferences prefs) {
  try {
    final json = jsonDecode(prefs.getString(_beforeKey) ?? '{}');
    return json is Map<String, Object?> ? json : const {};
  } on FormatException {
    return const {};
  }
}

/// Forgets that [userId] synced here. Has to happen before the account's
/// settings are removed: their absence would otherwise look like a change
/// and reset them everywhere.
///
/// In a [browser] the settings that came with the account go too, also when
/// its sync was switched off by now, and those from before come back. They
/// can name rooms and sites, and the browser may be somebody else's.
Future<void> forgetSync(
  SharedPreferences prefs,
  String userId, {
  bool browser = kIsWeb,
}) async {
  final taken = browser ? syncedSettingsHere(prefs, userId) : <SyncGroup>{};
  syncForgets++;
  await prefs.remove('$_statePrefix:$userId');
  await writeVoiceUnseen(prefs, userId, null);
  if (readSyncOwner(prefs) == userId) await writeSyncOwner(prefs, null);
  if (taken.isEmpty) return;
  final before = _settingsBefore(prefs);
  for (final group in taken) {
    replaceSharedSettings(prefs, group, userId, switch (before[group.name]) {
      final Map<String, Object?> items => items,
      _ => const {},
    });
  }
  await prefs.remove(_beforeKey);
  syncedSettingsRemoved.value++;
}

/// Counts [forgetSync]. Reading the preferences from disk takes a moment, and
/// puts back in memory what was removed during it.
int syncForgets = 0;

/// The groups of shared settings that came here with [userId]. Not its pins
/// and people: those are its own, and go with it in any case.
Set<SyncGroup> syncedSettingsHere(SharedPreferences prefs, String userId) =>
    (StoredSync.read(prefs, userId)?.taken ?? const {}).difference({
      SyncGroup.people,
    });

/// Counts how often a sign-out removed shared settings. The controllers still
/// hold them, and would write them back.
final syncedSettingsRemoved = ValueNotifier<int>(0);
