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
import 'package:shared_preferences/shared_preferences.dart';

import '../../bootstrap/matrix_bootstrap.dart';
import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';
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

/// Removes everything a tab that closed earlier was to take with it.
///
/// Runs in `main()` before an account is picked. After a reload, the
/// accounts the tab had on screen are still its own and stay. Each
/// account goes the way signing out of it would: the session ends at the
/// homeserver if it has not already, then its database, its values and its
/// settings are deleted and it leaves the list. An account another tab has
/// open is left alone.
Future<void> clearLeftAccounts(
  SharedPreferences prefs, {
  required bool encryptionAvailable,
}) async {
  // What the tab put away as it reloaded, or left behind as it closed
  // (`_leave`): back where the app looks for it, or deleted below.
  unstashBrowserValues(kBrowserValuesPrefix);
  final ownBefore = _ownAccounts();
  for (final entry in readAccounts(prefs).entries) {
    final key = entry.storageKey;
    if (ownBefore.contains(key) || staysLoggedIn(key)) continue;
    if (!await accountLocks.tryAcquire(key)) continue;
    debugPrint('Clearing away ${entry.userId}, whose tab was closed.');
    try {
      final client = await buildMatrixClient(
        encryptionAvailable: encryptionAvailable,
        storageKey: key,
      );
      try {
        await client.init(waitForFirstSync: false).timeout(_patience);
        // The tab that closed asked for this already; it may not have
        // arrived (offline, or a crash before the tab could ask).
        if (client.isLogged()) await client.logout().timeout(_patience);
      } catch (error) {
        debugPrint('Ending the session of ${entry.userId} failed: $error');
      } finally {
        await disposeAccountClient(client, key);
      }
    } catch (error) {
      debugPrint('Opening ${entry.userId} to clear it away failed: $error');
      await accountLocks.release(key);
    }
    await deleteAccountStorage(key);
    await deleteAccountSettings(prefs, entry.userId);
    writeBrowserValue(_stayKey(key), null);
    await forgetAccount(prefs, key);
  }
}

const _patience = Duration(seconds: 10);

Set<String> _ownAccounts() => {
  ...?readTabValue(_tabMarker)?.split(' ').where((key) => key.isNotEmpty),
};

/// The account on screen, for the moment the tab closes.
ActiveClient? _onScreen;
bool _watching = false;

/// Keeps track of the account on screen and, the first time, starts watching
/// for the tab to close. Watched by the app's root in a browser.
final browserSessionEffectsProvider = Provider<void>((ref) {
  if (!kIsWeb) return;
  final active = ref.watch(activeClientProvider);
  _onScreen = active;
  final own = _ownAccounts();
  if (own.add(active.storageKey)) writeTabValue(_tabMarker, own.join(' '));
  if (_watching) return;
  _watching = true;
  onPageLeave(_leave, back: _back);
});

/// What a tab does as it goes away, for an account that goes with it.
///
/// Its values move into the tab's own storage, which a reload finds and a
/// closed tab takes along. The session goes to the session worker
/// (`web/session_worker.js`), which ends it and deletes the database unless
/// the tab is back within a few seconds, that is, unless it was a reload.
/// Without the worker it ends here and now, reload or not; the next start
/// then clears the account away as well.
void _leave() {
  final active = _onScreen;
  if (active == null || staysLoggedIn(active.storageKey)) return;
  final client = active.client;
  stashBrowserValues(browserValuesPrefix(client.clientName));
  final homeserver = client.homeserver;
  final token = client.accessToken;
  if (homeserver == null || token == null) return;
  if (handSessionToWorker(
    homeserver: homeserver,
    accessToken: token,
    database: client.clientName,
  )) {
    return;
  }
  writeTabValue(_tabMarker, null);
  sendLogoutOnLeave(homeserver, token);
  unawaited(deleteBrowserDatabase(client.clientName));
}

/// A page shown again from the back-forward cache: what [_leave] handed
/// over may be gone already, so the accounts are cleared away as for a
/// closed tab.
void _back() => writeTabValue(_tabMarker, null);
