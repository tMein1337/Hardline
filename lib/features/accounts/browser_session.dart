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
/// browser's own reload button tells it nothing. So it hands the session to
/// a service worker (`web/session_worker.js`), which ends it a few seconds
/// later unless the page is back by then (`_leave`). And every start of the
/// app clears away what is left: an account that was to go with its tab,
/// whose tab is gone (no other tab holds its lock) and which this tab did
/// not have on screen before a reload. That also covers a crash, and a
/// browser without service workers.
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
import '../../core/storage/account_values.dart';
import 'account_registry.dart';
import 'account_settings_store.dart';
import 'active_client.dart';

/// In sessionStorage while this tab runs the app: the accounts it has had on
/// screen, space-separated, so that after a reload it knows them as its own.
const _tabMarker = 'hardline.tab';

String _stayKey(String storageKey) => 'hardline.stay_logged_in.$storageKey';

/// Whether [storageKey]'s account stays in this browser after its tab
/// closes. True when nothing is stored: sessions from before the choice.
bool staysLoggedIn(String storageKey) =>
    readBrowserValue(_stayKey(storageKey)) != 'false';

/// Stores the choice for [storageKey]'s account.
void setStaysLoggedIn(String storageKey, bool stay) =>
    writeBrowserValue(_stayKey(storageKey), stay ? 'true' : 'false');

/// Set in localStorage for each account a closing tab handed to the
/// session worker, with the time: until the worker has settled it, the
/// account is not a left one but possibly a reloading tab's.
String _leavingKey(String storageKey) => 'hardline.leaving.$storageKey';

/// Longer than the session worker ever waits (`web/session_worker.js`).
const _leavingFor = Duration(minutes: 3);

bool _isLeaving(String storageKey) {
  final since = int.tryParse(readBrowserValue(_leavingKey(storageKey)) ?? '');
  if (since == null) return false;
  final age = DateTime.now().millisecondsSinceEpoch - since;
  return age >= 0 && age < _leavingFor.inMilliseconds;
}

/// Removes everything a tab that closed earlier was to take with it.
///
/// Runs in `main()` before an account is picked. After a reload, the
/// accounts the tab had on screen are still its own and stay. Each other
/// account that was to go with its tab goes the way signing out of it
/// would: the logout is sent to the homeserver (not waited for: nothing
/// here may wait on the network), its database, its values and its settings
/// are deleted and it leaves the list. An account another tab has open, or
/// one a tab handed to the session worker a moment ago (perhaps a reload
/// still under way), is left alone.
Future<void> clearLeftAccounts(
  SharedPreferences prefs, {
  required bool encryptionAvailable,
}) async {
  // What the tab put away as it reloaded, or left behind as it closed
  // (`_leave`): back where the app looks for it, or deleted below.
  unstashBrowserValues(kBrowserValuesPrefix);
  final ownBefore = _ownAccounts();
  for (final key in ownBefore) {
    writeBrowserValue(_leavingKey(key), null);
  }
  for (final entry in readAccounts(prefs).entries) {
    final key = entry.storageKey;
    if (ownBefore.contains(key) || staysLoggedIn(key) || _isLeaving(key)) {
      continue;
    }
    if (!await accountLocks.tryAcquire(key)) continue;
    try {
      debugPrint('Clearing away ${entry.userId}, whose tab was closed.');
      final session = await _storedSession(key, encryptionAvailable);
      // Building the client gives the lock back when the store does not
      // open. Nothing is deleted then unless it can be taken again: another
      // tab may have the account open by now.
      if (!accountLocks.holds(key) && !await accountLocks.tryAcquire(key)) {
        continue;
      }
      // The tab that closed asked for this already; it may not have arrived
      // (offline, or a crash before the tab could ask).
      if (session != null) sendLogout(session.homeserver, session.token);
      final clientName = accountClientName(key);
      await deleteBrowserDatabase(clientName);
      removeBrowserValues(browserValuesPrefix(clientName));
      await deleteAccountSettings(prefs, entry.userId);
      writeBrowserValue(_stayKey(key), null);
      writeBrowserValue(_leavingKey(key), null);
      await forgetAccount(prefs, key);
    } finally {
      await accountLocks.release(key);
    }
  }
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

Set<String> _ownAccounts() => {
  ...?readTabValue(_tabMarker)?.split(' ').where((key) => key.isNotEmpty),
};

/// The account on screen, for the moment the tab closes.
ActiveClient? _onScreen;

/// The sessions of accounts this tab showed before the one on screen, as
/// they were when they left the screen: a closing tab takes them along too.
final _offScreen = <String, LeftSession>{};

bool _watching = false;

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
  _onScreen = active;
  final own = _ownAccounts();
  if (own.add(active.storageKey)) writeTabValue(_tabMarker, own.join(' '));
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
/// one on screen and any it showed before, unless they stay logged in.
///
/// Their values move into the tab's own storage, which a reload finds and a
/// closed tab takes along. The sessions go to the session worker
/// (`web/session_worker.js`), which ends them and deletes the databases
/// unless the tab is back in time, that is, unless it was a reload. Without
/// the worker they end here and now, reload or not; the next start then
/// clears the accounts away as well.
void _leave() {
  final sessions = <String, LeftSession>{
    for (final MapEntry(:key, :value) in _offScreen.entries)
      if (!staysLoggedIn(key)) key: value,
  };
  final active = _onScreen;
  if (active != null && !staysLoggedIn(active.storageKey)) {
    if (_sessionOf(active.client) case final session?) {
      sessions[active.storageKey] = session;
    }
  }
  for (final session in sessions.values) {
    stashBrowserValues(browserValuesPrefix(session.database));
  }
  if (sessions.isEmpty) return;
  if (handSessionsToWorker(sessions.values.toList())) {
    final now = '${DateTime.now().millisecondsSinceEpoch}';
    for (final key in sessions.keys) {
      writeBrowserValue(_leavingKey(key), now);
    }
    return;
  }
  writeTabValue(_tabMarker, null);
  for (final session in sessions.values) {
    sendLogout(session.homeserver, session.token);
    unawaited(deleteBrowserDatabase(session.database));
  }
}

/// A page shown again from the back-forward cache: what [_leave] handed
/// over may be gone already, so the accounts are cleared away as for a
/// closed tab.
void _back() => writeTabValue(_tabMarker, null);
