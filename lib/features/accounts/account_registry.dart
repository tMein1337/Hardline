// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/reload_prefs.dart';
import '../../core/providers/injected_providers.dart';
import 'account_entry.dart';

const _prefsKey = 'accounts_v1';

/// Sessions that a new sign-in to the same account replaced and that could
/// not be ended yet, because their room keys are nowhere else. In no list of
/// accounts, but still a store with a session in it.
const _replacedKey = 'replaced_sessions_v1';

/// The replaced sessions: storage key and user id.
Map<String, String> readReplacedSessions(SharedPreferences prefs) {
  final accounts = readAccounts(prefs);
  // Noted before its row went, which it may not have after all.
  return _allReplaced(prefs)
    ..removeWhere((storageKey, _) => accounts.byKey(storageKey) != null);
}

Map<String, String> _allReplaced(SharedPreferences prefs) => {
  for (final entry in prefs.getStringList(_replacedKey) ?? const <String>[])
    if (entry.split(' ') case [final storageKey, final userId])
      storageKey: userId,
};

Future<void> _replacedChange = Future.value();

/// Applies [change] to the replaced sessions as they are on disk, one change
/// at a time, for the reasons [AccountRegistry._mutate] gives: another window
/// may have noted one since.
Future<void> changeReplacedSessions(
  SharedPreferences prefs,
  void Function(Map<String, String> sessions) change,
) {
  final run = _replacedChange.then((_) async {
    await reloadPrefs(prefs);
    final sessions = _allReplaced(prefs);
    change(sessions);
    sessions.isEmpty
        ? await prefs.remove(_replacedKey)
        : await prefs.setStringList(_replacedKey, [
            for (final MapEntry(:key, :value) in sessions.entries)
              '$key $value',
          ]);
  });
  _replacedChange = run.catchError((Object _) {});
  return run;
}

/// Reads the registry straight from preferences, without a provider container.
///
/// `main()` needs this: choosing which database to open is the very first
/// decision the app makes, and it happens before `runApp`.
AccountsState readAccounts(SharedPreferences prefs) {
  final raw = prefs.getString(_prefsKey);
  if (raw == null) return const AccountsState.empty();
  try {
    return AccountsState.fromJson(jsonDecode(raw) as Map<String, Object?>);
  } catch (error, stack) {
    // Losing the account list means one re-login, which is survivable.
    // Refusing to start is not.
    debugPrint('Ignoring unreadable account registry: $error\n$stack');
    return const AccountsState.empty();
  }
}

/// Forgets every account this machine has stored.
///
/// The counterpart to `deleteAccountStorage`, and used with it in exactly one
/// place: the lock screen's last resort, where a forgotten passphrase leaves
/// nothing to open and the registry would otherwise still name accounts whose
/// databases have just been deleted.
Future<void> forgetAllAccounts(SharedPreferences prefs) async {
  await prefs.remove(_prefsKey);
  await prefs.remove(_replacedKey);
}

/// Which account to open on launch.
///
/// Falls back to [kDefaultStorageKey] when nothing is registered, which is what
/// adopts the pre-multi-account database: an existing installation has a
/// session in it and finds itself still signed in.
String bootStorageKey(AccountsState accounts) =>
    accounts.activeStorageKey ?? kDefaultStorageKey;

/// Which accounts the app remembers, and which one is live.
///
/// Flat key, not namespaced by user: this *is* the list of users, so keying it
/// by one of them would be circular. It belongs to the machine, like the theme.
///
/// Reads synchronously from the preferences injected in `main()`, because the
/// very first thing the app has to do is decide which database to open — there
/// is no frame to spare for an async read.
class AccountRegistry extends Notifier<AccountsState> {
  @override
  AccountsState build() => readAccounts(ref.watch(prefsProvider));

  /// Adds an account, or refreshes what we cache about an existing one.
  ///
  /// Matched on storage key rather than user id so that re-logging into the
  /// same account through "Add account" replaces the row instead of listing the
  /// person twice — the new session owns a different database, and the old one
  /// is dead the moment its token is gone.
  Future<void> upsert(AccountEntry entry) => _mutate((current) {
    final existing = current.entries.indexWhere(
      (e) => e.storageKey == entry.storageKey || e.userId == entry.userId,
    );
    final entries = [...current.entries];
    if (existing == -1) {
      entries.add(entry);
    } else {
      // The session can be listed under one row and the person under another.
      entries
        ..[existing] = entry
        ..removeWhere(
          (e) =>
              !identical(e, entry) &&
              (e.storageKey == entry.storageKey || e.userId == entry.userId),
        );
    }
    return current.copyWith(entries: entries);
  });

  /// Updates the cached profile of an account already in the list.
  ///
  /// A no-op for an unknown key, so callers can fire this from a profile
  /// listener without first checking whether the account is registered.
  Future<void> refreshProfile(
    String storageKey, {
    String? displayName,
    String? avatarUrl,
  }) {
    // Checked against what this window knows first, so that a profile listener
    // firing with nothing new does not read the preferences file every time.
    final known = state.byKey(storageKey);
    if (known == null ||
        known.copyWith(displayName: displayName, avatarUrl: avatarUrl) ==
            known) {
      return Future.value();
    }
    return _mutate((current) {
      final entry = current.byKey(storageKey);
      if (entry == null) return current;
      final next = entry.copyWith(
        displayName: displayName,
        avatarUrl: avatarUrl,
      );
      return current.copyWith(
        entries: [
          for (final e in current.entries)
            e.storageKey == storageKey ? next : e,
        ],
      );
    });
  }

  Future<void> remove(String storageKey) => _mutate((current) {
    final entries = [
      for (final e in current.entries)
        if (e.storageKey != storageKey) e,
    ];
    // Never leave `active` pointing at a removed account: everything downstream
    // reads the active key to decide which database to open.
    final active = current.activeStorageKey == storageKey
        ? entries.firstOrNull?.storageKey
        : current.activeStorageKey;

    return AccountsState(entries: entries, activeStorageKey: active);
  });

  /// Takes over what other windows have changed.
  Future<void> reload() => _mutate((current) => current);

  Future<void> setActive(String storageKey) =>
      _mutate((current) => current.copyWith(activeStorageKey: storageKey));

  /// The last write, so the next one starts after it.
  Future<void> _pending = Future.value();

  /// Applies [change] to the list as it is **on disk**, not as this window
  /// last saw it.
  ///
  /// Another Hardline window (see `account_windows.dart`) may have added,
  /// removed or renamed an account since this one started. Writing this
  /// window's copy back would undo that; re-reading first means each change
  /// touches only what it is about. Writes are chained because the re-read
  /// and the write are two steps, and two changes from this window must not
  /// both start from the same read.
  Future<void> _mutate(AccountsState Function(AccountsState current) change) {
    final run = _pending.then((_) async {
      final prefs = ref.read(prefsProvider);
      await reloadPrefs(prefs);
      final next = change(readAccounts(prefs));
      state = next;
      await prefs.setString(_prefsKey, jsonEncode(next.toJson()));
    });
    _pending = run.catchError((Object _) {});
    return run;
  }
}

final accountRegistryProvider =
    NotifierProvider<AccountRegistry, AccountsState>(AccountRegistry.new);
