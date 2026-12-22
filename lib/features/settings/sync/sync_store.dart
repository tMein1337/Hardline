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

/// What this computer remembers about syncing one account's settings.
@immutable
class StoredSync {
  const StoredSync({
    required this.on,
    this.groups = const {},
    this.known = const {},
    this.seenDeletion,
  });

  /// False also stands for "asked, and answered no".
  final bool on;
  final Set<SyncGroup> groups;
  final Map<SyncGroup, Map<String, KnownItem>> known;

  /// The last deletion of the synced copy this computer knows about. One it
  /// does not know switches its sync off.
  final String? seenDeletion;

  StoredSync copyWith({
    bool? on,
    Set<SyncGroup>? groups,
    Map<SyncGroup, Map<String, KnownItem>>? known,
  }) => StoredSync(
    on: on ?? this.on,
    groups: groups ?? this.groups,
    known: known ?? this.known,
    seenDeletion: seenDeletion,
  );

  /// Null when nothing was ever chosen for [userId] here.
  static StoredSync? read(SharedPreferences prefs, String userId) {
    final raw = prefs.getString('$_statePrefix:$userId');
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final names = json['groups'];
      final known = json['known'];
      return StoredSync(
        on: json['on'] == true,
        groups: {
          for (final group in SyncGroup.values)
            if (names is List && names.contains(group.name)) group,
        },
        known: {
          for (final group in SyncGroup.values)
            if (known is Map)
              if (known[group.name] case final Map<String, Object?> items)
                group: {
                  for (final MapEntry(:key, :value) in items.entries)
                    if (value case [final String print, final int time])
                      key: KnownItem(print, time),
                },
        },
        seenDeletion: json['deletion'] as String?,
      );
    } catch (error) {
      debugPrint('Ignoring unreadable sync state: $error');
      return const StoredSync(on: false);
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
              item.key: [item.value.print, item.value.time],
          },
      },
      'deletion': ?seenDeletion,
    }),
  );
}

String? readSyncOwner(SharedPreferences prefs) => prefs.getString(_ownerKey);

Future<void> writeSyncOwner(SharedPreferences prefs, String? userId) =>
    userId == null
    ? prefs.remove(_ownerKey)
    : prefs.setString(_ownerKey, userId);

/// Forgets that [userId] synced here. Has to happen before the account's
/// settings are removed: their absence would otherwise look like a change
/// and reset them everywhere.
///
/// In a browser the settings that came with the account go too. They can
/// name rooms and sites, and the browser may be somebody else's.
Future<void> forgetSync(SharedPreferences prefs, String userId) async {
  await prefs.remove('$_statePrefix:$userId');
  if (readSyncOwner(prefs) != userId) return;
  await writeSyncOwner(prefs, null);
  if (kIsWeb) await removeSyncedSettings(prefs);
}
