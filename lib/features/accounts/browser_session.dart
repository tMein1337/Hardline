// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// "Stay logged in", the web build's answer to a computer that is not yours.
///
/// Off, an account lasts as long as the tab: closing it ends the session at
/// the homeserver and deletes everything the browser holds for the account
/// (its IndexedDB database and its values in localStorage). Reloading keeps
/// it. On, the browser keeps the account until someone logs out, as the
/// desktop app does.
///
/// The choice is per account, in localStorage beside the account's other
/// values. An account with no choice stored was signed in before there was
/// one, and stays.
///
/// A page cannot tell, as it goes away, a closing tab from a reload: the
/// browser's own reload button tells it nothing. So it hands its sessions to
/// a service worker (`web/session_worker.js`), which ends each a few seconds
/// later unless a page of the site has that account open by then: the
/// reloaded tab, or another one (`_leave`). And every start of the app
/// clears away what is left: an account that was to go with its tab, whose
/// tab is gone (no other tab holds its lock) and which this tab did not have
/// on screen before a reload. That also covers a crash, and a browser
/// without service workers.
///
/// Only the account on screen survives a reload; others the tab showed
/// before go as they would with the tab.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Client;
import 'package:shared_preferences/shared_preferences.dart';

import '../../bootstrap/matrix_bootstrap.dart';
import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';
import '../../core/platform/left_session.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/storage/account_values.dart';
import 'account_entry.dart';
import 'account_registry.dart';
import 'account_settings_store.dart';
import 'active_client.dart';

/// In sessionStorage while this tab runs the app: the account on screen, so
/// that after a reload the tab knows it as its own.
const _tabMarker = 'hardline.tab';

String _stayKey(String storageKey) => 'hardline.stay_logged_in.$storageKey';

/// Whether [storageKey]'s account stays in this browser after its tab
/// closes. True when nothing is stored: sessions from before the choice.
bool staysLoggedIn(String storageKey) =>
    readBrowserValue(_stayKey(storageKey)) != 'false';

/// Stores the choice for [storageKey]'s account.
void setStaysLoggedIn(String storageKey, bool stay) =>
    writeBrowserValue(_stayKey(storageKey), stay ? 'true' : 'false');

/// Set in localStorage, with the time, for the account a closing tab had on
/// screen and handed to the session worker: until the worker has settled
/// it, it may be a reloading tab's, and no other tab opens or clears it.
String _leavingKey(String storageKey) => 'hardline.leaving.$storageKey';

/// Longer than the session worker ever waits (`web/session_worker.js`).
const _leavingFor = Duration(minutes: 3);

/// Whether a tab handed [storageKey]'s account to the session worker a
/// moment ago, so that it is not this tab's to open.
bool accountIsLeaving(String storageKey) {
  final since = int.tryParse(readBrowserValue(_leavingKey(storageKey)) ?? '');
  if (since == null) return false;
  final age = DateTime.now().millisecondsSinceEpoch - since;
  return age >= 0 && age < _leavingFor.inMilliseconds;
}

/// In sessionStorage: when the page last went away (`_leave`).
const _leftAt = 'hardline.left_at';

/// Longer than a reload takes, shorter than quitting and restarting the
/// browser usually does.
const _reloadWithin = Duration(minutes: 2);

/// The account this tab had on screen, when this start is a reload of it a
/// moment ago. Not for a tab the browser restored from an earlier session,
/// which comes back with its sessionStorage too, nor for one that was sent
/// to the address again: those start as new tabs would.
String? _reloadedAccount() {
  final own = readTabValue(_tabMarker);
  final leftAt = int.tryParse(readTabValue(_leftAt) ?? '');
  writeTabValue(_leftAt, null);
  final ago = DateTime.now().millisecondsSinceEpoch - (leftAt ?? 0);
  if (own == null ||
      leftAt == null ||
      !pageWasReloaded() ||
      ago < 0 ||
      ago > _reloadWithin.inMilliseconds) {
    writeTabValue(_tabMarker, null);
    return null;
  }
  return own;
}

/// The account this tab had on screen, kept across a reload.
String? tabAccount() => readTabValue(_tabMarker);

bool _noAccount = false;

/// For a page that opens no account at all (a notice in its place): it
/// tells the session worker so, which otherwise waits for it to.
void pageHasNoAccount() {
  _noAccount = true;
  announceOpenDatabases();
}

/// Starts the session worker, as early as the app can. Web only.
void startBrowserSession() {
  unawaited(
    startSessionWorker(
      // Nothing until the app is on an account: a reloading tab that said
      // "none" too early would see its own account ended.
      () => switch ((_onScreen, _startingOn)) {
        (final active?, _) => [
          active.client.clientName,
          for (final session in _offScreen.values) session.database,
        ],
        (null, final own?) => [accountClientName(own)],
        (null, null) => _noAccount ? const [] : null,
      },
      gone: (database) => _gone?.call(database),
    ),
  );
}

/// The account a reloaded tab is starting on, from the moment it knows it:
/// told to the session worker straight away, before the app takes however
/// long it takes to start, so that the worker does not end it meanwhile.
String? _startingOn;

/// What to do when the session worker has ended an account this tab lists.
void Function(String database)? _gone;

/// Removes everything a tab that closed earlier was to take with it.
///
/// Runs in `main()` before an account is picked. After a reload, the
/// account the tab had on screen is still its own and stays. Each other
/// account that was to go with its tab goes the way signing out of it
/// would: the logout is sent to the homeserver (not waited for: nothing
/// here may wait on the network), its database, its values and its settings
/// are deleted and it leaves the list. An account another tab has open, or
/// one a tab handed to the session worker a moment ago, is left alone.
Future<void> clearLeftAccounts(
  SharedPreferences prefs, {
  required bool encryptionAvailable,
}) async {
  // A duplicated tab, or one the browser restored, does not inherit the
  // original's account or its values.
  await claimTabStorage([_tabMarker], prefixes: [kBrowserValuesPrefix]);
  final own = _reloadedAccount();
  if (own != null) {
    _startingOn = own;
    announceOpenDatabases();
  }
  // What the tab put away as it reloaded (`_leave`): back where the app looks
  // for it. Only its own account's. Its lock first: the mark that keeps
  // other tabs off it goes only once the lock does that instead.
  if (own != null) {
    if (await _takeOwnLock(own)) writeBrowserValue(_leavingKey(own), null);
    unstashBrowserValues(browserValuesPrefix(accountClientName(own)));
  }
  dropStashedValues(kBrowserValuesPrefix);
  final accounts = readAccounts(prefs);
  Future<void> clearAway(
    String key,
    String? userId, {
    bool listed = true,
  }) async {
    // A store in no list stays only when it was to: one with no choice
    // stored is new and empty, but for the default store, which an account
    // from before the list may still use.
    final stays = listed || key == kDefaultStorageKey
        ? staysLoggedIn(key)
        : readBrowserValue(_stayKey(key)) == 'true';
    if (key == own || stays || accountIsLeaving(key)) return;
    // Another tab still lists it, having switched to another account.
    if (await browserLockHeld(_keptLock(key))) return;
    if (!await accountLocks.tryAcquire(key)) return;
    try {
      debugPrint('Clearing away $key, whose tab was closed.');
      final session = await _storedSession(key, encryptionAvailable);
      // Building the client gives the lock back when the store does not
      // open. Nothing is deleted then unless it can be taken again: another
      // tab may have the account open by now.
      if (!accountLocks.holds(key) && !await accountLocks.tryAcquire(key)) {
        return;
      }
      // The tab that closed asked for this already; it may not have arrived
      // (offline, a crash, or no session worker). Tried once more, without
      // waiting: the database goes either way, and the token with it. A
      // session the homeserver still has then is of no use to anyone here,
      // and can be ended from another device under Sessions.
      if (session != null) sendLogout(session.homeserver, session.token);
      final clientName = accountClientName(key);
      await deleteBrowserDatabase(clientName);
      removeBrowserValues(browserValuesPrefix(clientName));
      if (userId != null) await deleteAccountSettings(prefs, userId);
      writeBrowserValue(_stayKey(key), null);
      writeBrowserValue(_leavingKey(key), null);
      if (accounts.byKey(key) != null) await forgetAccount(prefs, key);
    } finally {
      await accountLocks.release(key);
    }
  }

  for (final entry in accounts.entries) {
    await clearAway(entry.storageKey, entry.userId);
  }
  // Stores in no list: an account being added when its tab closed, or an
  // empty one a tab started on and left. Only those that were not to stay.
  for (final name in await browserDatabaseNames()) {
    final key = storageKeyForClientName(name);
    if (key == null || accounts.byKey(key) != null) continue;
    if (key == tabAccount()) continue;
    await clearAway(key, null, listed: false);
  }
}

/// Held by a tab for each account it has shown, while the tab lives: another
/// tab starting does not clear away an account the first one switched away
/// from and still lists.
String _keptLock(String storageKey) => 'hardline-kept-$storageKey';

/// Takes the lock of the account a reloaded tab is starting on, which the
/// page before may still hold for a moment. `main` finds it held already.
Future<bool> _takeOwnLock(String storageKey) async {
  for (var attempt = 0; attempt < 15; attempt++) {
    if (await accountLocks.tryAcquire(storageKey)) return true;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  return false;
}

/// The homeserver and token stored for [storageKey]'s account, read straight
/// from its database, or null. The lock stays taken.
Future<({Uri homeserver, String token})?> _storedSession(
  String storageKey,
  bool encryptionAvailable,
) async {
  try {
    final client = await buildMatrixClient(
      encryptionAvailable: encryptionAvailable,
      storageKey: storageKey,
    );
    try {
      final stored = await client.database
          .getClient(client.clientName)
          .timeout(const Duration(seconds: 10));
      final homeserver = Uri.tryParse('${stored?['homeserver_url'] ?? ''}');
      final token = stored?['token'];
      if (homeserver == null || !homeserver.hasScheme || token is! String) {
        return null;
      }
      return (homeserver: homeserver, token: token);
    } finally {
      await client.dispose();
    }
  } catch (error) {
    debugPrint('Reading the session of $storageKey failed: $error');
    return null;
  }
}

/// The account on screen, for the moment the tab closes.
ActiveClient? _onScreen;

/// Accounts this tab showed before the one on screen, with their sessions
/// as they were when they left the screen: a closing tab hands them over
/// too.
final _offScreen = <String, LeftSession>{};

/// Accounts being added ("Add account") that are signed in but not on
/// screen yet: in no list, so only a closing tab can take them along.
final _adding = <String, Client>{};

bool _watching = false;

/// Notes an account that "Add account" has signed in, until it is on screen
/// or [forgetAddedSession] is called because it was dropped.
void noteAddedSession(String storageKey, Client client) {
  if (kIsWeb) _adding[storageKey] = client;
}

void forgetAddedSession(String storageKey) => _adding.remove(storageKey);

/// Keeps track of the accounts on screen and, the first time, starts
/// watching for the tab to close. Watched by the app's root in a browser.
final browserSessionEffectsProvider = Provider<void>((ref) {
  if (!kIsWeb) return;
  final active = ref.watch(activeClientProvider);
  final previous = _onScreen;
  if (previous != null && previous.storageKey != active.storageKey) {
    final session = _sessionOf(previous.client);
    if (session != null) _offScreen[previous.storageKey] = session;
  }
  _offScreen.remove(active.storageKey);
  // Taken while the account is on screen, and kept: once the tab switches
  // away, the account's own lock goes at once, and this one must already be
  // there.
  unawaited(tryBrowserLock(_keptLock(active.storageKey)));
  _adding.remove(active.storageKey);
  _onScreen = active;
  writeTabValue(_tabMarker, active.storageKey);
  announceOpenDatabases();
  // Ended by the session worker after another tab closed: gone from this
  // tab's list too.
  _gone = (database) {
    final key = storageKeyForClientName(database);
    if (key == null || key == _onScreen?.storageKey) return;
    _offScreen.remove(key);
    removeBrowserValues(browserValuesPrefix(database));
    unawaited(() async {
      // From the list as it is now, not as this tab last read it: another
      // tab may have added the account since.
      final prefs = ref.read(prefsProvider);
      await prefs.reload();
      final entry = readAccounts(prefs).byKey(key);
      if (entry != null) await deleteAccountSettings(prefs, entry.userId);
      await ref.read(accountRegistryProvider.notifier).remove(key);
      // Only once it is out of the list: without its choice, an account
      // counts as one that stays.
      writeBrowserValue(_stayKey(key), null);
      writeBrowserValue(_leavingKey(key), null);
    }());
  };
  if (_watching) return;
  _watching = true;
  onPageLeave(_leave, back: _back);
});

LeftSession? _sessionOf(Client client) {
  final homeserver = client.homeserver;
  final token = client.accessToken;
  if (homeserver == null || token == null) return null;
  return (homeserver: homeserver, token: token, database: client.clientName);
}

/// What a tab does as it goes away, for the accounts that go with it: the
/// one on screen, any it showed before and any being added, unless they
/// stay logged in.
///
/// The values of the one on screen move into the tab's own storage, which a
/// reload finds and a closed tab takes along. The sessions go to the session
/// worker (`web/session_worker.js`), which ends each and deletes its
/// database unless a page of the site has that account open in time: the
/// reloaded tab, or another one.
///
/// A reload the page asked for itself ([reload]) keeps them all where they
/// are, but for the values of the one on screen, put away for the reloaded
/// page to find.
///
/// Without the worker, the one on screen and those being added end here and
/// now, reload or not, since the page cannot tell. The databases of those in
/// the list stay for the next start to clear, which ends the session again
/// should this request not get through. The others the tab showed before are
/// left to that start too: another tab may have one of them open.
void _leave({required bool reload}) {
  writeTabValue(_leftAt, '${DateTime.now().millisecondsSinceEpoch}');
  final active = _onScreen;
  final activeSession = active == null || staysLoggedIn(active.storageKey)
      ? null
      : _sessionOf(active.client);
  final adding = [
    for (final MapEntry(:key, :value) in _adding.entries)
      if (!staysLoggedIn(key)) ?_sessionOf(value),
  ];
  if (activeSession != null) {
    stashBrowserValues(browserValuesPrefix(activeSession.database));
  }
  if (reload) return;
  final sessions = [
    ?activeSession,
    ...adding,
    for (final MapEntry(:key, :value) in _offScreen.entries)
      if (!staysLoggedIn(key)) value,
  ];
  if (sessions.isEmpty) return;
  if (handSessionsToWorker(sessions)) {
    if (activeSession != null) {
      writeBrowserValue(
        _leavingKey(active!.storageKey),
        '${DateTime.now().millisecondsSinceEpoch}',
      );
    }
    return;
  }
  writeTabValue(_tabMarker, null);
  if (activeSession != null) {
    sendLogout(activeSession.homeserver, activeSession.token);
  }
  for (final session in adding) {
    sendLogout(session.homeserver, session.token);
    unawaited(deleteBrowserDatabase(session.database));
  }
}

/// A page shown again from the back-forward cache, about to load anew: what
/// [_leave] handed over may be gone already, so its account is cleared away
/// as for a closed tab rather than opened.
void _back() {
  final own = readTabValue(_tabMarker);
  if (own != null) writeBrowserValue(_leavingKey(own), null);
  writeTabValue(_tabMarker, null);
}
