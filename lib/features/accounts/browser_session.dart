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
/// An account that does not stay lives only while it is on screen: switching
/// to another account ends it as closing the tab would.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' show Client;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/reload_prefs.dart';
import '../../bootstrap/matrix_bootstrap.dart';
import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';
import '../../core/platform/browser_media_cache.dart'
    if (dart.library.js_interop) '../../core/platform/browser_media_cache_web.dart';
import '../../core/platform/left_session.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/storage/account_values.dart';
import '../notifications/web_push.dart'
    show abandonPush, pushBrowserProvider, pushSessionCleared, pushSessionEnded;
import 'account_actions.dart';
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

/// The choice as stored for [storageKey]'s account, to put back with
/// [restoreStayChoice].
String? storedStayChoice(String storageKey) =>
    readBrowserValue(_stayKey(storageKey));

void restoreStayChoice(String storageKey, String? stored) =>
    writeBrowserValue(_stayKey(storageKey), stored);

/// Stores the choice for [storageKey]'s account. False when the browser did
/// not keep it (storage full or blocked).
bool setStaysLoggedIn(String storageKey, bool stay) {
  final value = stay ? 'true' : 'false';
  writeBrowserValue(_stayKey(storageKey), value);
  return readBrowserValue(_stayKey(storageKey)) == value;
}

/// Set in localStorage, with the time, for the account a closing tab had on
/// screen and handed to the session worker: until the worker has settled
/// it, it may be a reloading tab's, and no other tab opens or clears it.
String _leavingKey(String storageKey) => 'hardline.leaving.$storageKey';

/// Longer than the session worker ever waits for a reload (`BACK_WAIT_MS`
/// in `web/session_worker.js`), and than [_reloadWithin].
const _leavingFor = Duration(seconds: 150);

/// Whether a tab handed [storageKey]'s account to the session worker a
/// moment ago, or this tab is ending it, so that it is not this tab's to
/// open.
bool accountIsLeaving(String storageKey) {
  if (_ending.contains(storageKey)) return true;
  final since = int.tryParse(readBrowserValue(_leavingKey(storageKey)) ?? '');
  if (since == null) return false;
  final age = DateTime.now().millisecondsSinceEpoch - since;
  return age >= 0 && age < _leavingFor.inMilliseconds;
}

/// Whether this tab may switch to [storageKey]'s account. Not to one that
/// does not stay: that lives only in the tab it is on screen in, so it is
/// another tab's, or one whose tab is gone and which the next start clears
/// away. Nor to one being handed over or ended.
bool canSwitchTo(String storageKey) =>
    staysLoggedIn(storageKey) && !accountIsLeaving(storageKey);

/// In localStorage: since when an account that was to go could not be
/// logged out (offline, the homeserver down).
String _failedKey(String storageKey) => 'hardline.logout_failed.$storageKey';

/// How long such an account is kept, for another try at each start. After
/// that it goes all the same: on a computer that is not yours, nothing of it
/// should stay for good. Its session is then of no use without the token,
/// and can be ended from another device under Sessions.
const _keepForRetries = Duration(days: 1);

/// After a failed logout: whether to keep [storageKey]'s account for
/// another try.
bool _keepForAnotherTry(String storageKey) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final since = int.tryParse(readBrowserValue(_failedKey(storageKey)) ?? '');
  if (since == null) {
    writeBrowserValue(_failedKey(storageKey), '$now');
    return true;
  }
  return now - since < _keepForRetries.inMilliseconds;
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
///
/// A tab the browser discarded to save memory goes without a word too, and
/// gives up its locks: until it is shown again, it cannot be told from a
/// closed one, and another tab starting meanwhile clears its account away.
/// For an account that is not to outlive its tab unseen, that is the safe
/// side.
String? _reloadedAccount() {
  final own = readTabValue(_tabMarker);
  final leftAt = int.tryParse(readTabValue(_leftAt) ?? '');
  writeTabValue(_leftAt, null);
  final ago = DateTime.now().millisecondsSinceEpoch - (leftAt ?? 0);
  // A tab the browser discarded to save memory and loads again now went
  // without a word (no `pagehide`), and keeps its account, unless another
  // tab has taken it for a closed one's and cleared it meanwhile.
  if (own != null && pageWasDiscarded()) return own;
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

/// For a start whose [clearLeftAccounts] failed: the tab's account is not
/// known to be its own, and the tab lets go of it.
Future<void> forgetTabAccount() async {
  writeTabValue(_tabMarker, null);
  final own = _startingOn;
  _startingOn = null;
  if (own != null) await accountLocks.release(own);
}

bool _noAccount = false;

/// For a page that opens no account at all (a notice in its place): it
/// tells the session worker so, which otherwise waits for it to.
void pageHasNoAccount() {
  _noAccount = true;
  _startingOn = null;
  announceOpenDatabases();
}

/// Starts the session worker, and watches for the page going away, as early
/// as the app can: a reload while the app is still starting is a reload too.
/// Web only.
void startBrowserSession() {
  onPageLeave(_leave, back: _back);
  unawaited(
    startSessionWorker(
      // Nothing until the app is on an account: a reloading tab that said
      // "none" too early would see its own account ended.
      () => switch ((_onScreen, _startingOn)) {
        (final active?, _) => _databasesOf(active.storageKey),
        (null, final own?) => _databasesOf(own),
        (null, null) => _noAccount ? const [] : null,
      },
      gone: (database, {required expired}) => _gone?.call(database, expired),
    ),
  );
}

/// The account a reloaded tab is starting on, from the moment it knows it:
/// told to the session worker straight away, before the app takes however
/// long it takes to start, so that the worker does not end it meanwhile.
String? _startingOn;

/// What to do when the session worker has ended an account this tab lists.
void Function(String database, bool expired)? _gone;

/// Removes everything a tab that closed earlier was to take with it.
///
/// Runs in `main()` before an account is picked. After a reload, the
/// account the tab had on screen is still its own and stays. Each other
/// account that was to go with its tab goes the way signing out of it
/// would, in the background: once the homeserver has ended its session, its
/// database, its values and its settings are deleted and it leaves the list.
/// An account another tab has open, or one a tab handed to the session
/// worker a moment ago, is left alone.
Future<void> clearLeftAccounts(
  SharedPreferences prefs, {
  required bool encryptionAvailable,
}) async {
  _prefs = prefs;
  // A duplicated tab, or one the browser restored, does not inherit the
  // original's account or its values.
  await claimTabStorage([_tabMarker], prefixes: [kBrowserValuesPrefix]);
  var own = _reloadedAccount();
  // Its lock first, which the page before may still hold for a moment: the
  // mark that keeps other tabs off the account goes only once the lock does
  // that instead, and the session worker hears of it only then. Without the
  // lock this start is not the account's.
  if (own != null && !await _takeOwnLock(own)) {
    writeTabValue(_tabMarker, null);
    own = null;
  }
  if (own != null) {
    writeBrowserValue(_leavingKey(own), null);
    _startingOn = own;
    announceOpenDatabases();
    // What the tab put away as it reloaded (`_leave`): back where the app
    // looks for it. Only its own account's.
    unstashBrowserValues(browserValuesPrefix(accountClientName(own)));
  }
  dropStashedValues(kBrowserValuesPrefix);
  final accounts = readAccounts(prefs);
  final databases = await browserDatabaseNames();
  Future<void> clearAway(
    String key,
    String? userId, {
    bool listed = true,
  }) async {
    // A store in no list cannot be reached from the app, so it goes even if
    // it was to stay (an account being added when its tab closed), but for
    // the default store, which an account from before the list may use.
    final stays = listed || key == kDefaultStorageKey
        ? staysLoggedIn(key)
        : false;
    if (key == own || stays) return;
    // Never the account this tab has on screen by now, or is about to: the
    // lock this tab holds would not keep this off it.
    if (key == _onScreen?.storageKey ||
        key == tabAccount() ||
        accountLocks.holds(key)) {
      return;
    }
    if (accountIsLeaving(key)) {
      // Unless the session worker is done with it already: it deletes the
      // database only once the session has ended. What is left is the
      // entry, which no tab heard about while none was open.
      final clientName = accountClientName(key);
      if (databases == null || databases.contains(clientName)) return;
      if (!listed || !await accountLocks.tryAcquire(key)) return;
      try {
        await pushSessionCleared(await _appContainer.future, key, clientName);
        removeBrowserValues(browserValuesPrefix(clientName));
        if (userId != null) await deleteAccountSettings(prefs, userId);
        await (await _appRegistry.future).remove(key);
        // Without its choice an account counts as one that stays: only now
        // that it is out of the list.
        writeBrowserValue(_stayKey(key), null);
        writeBrowserValue(_leavingKey(key), null);
        writeBrowserValue(_failedKey(key), null);
      } finally {
        await accountLocks.release(key);
      }
      return;
    }
    if (!await accountLocks.tryAcquire(key)) return;
    try {
      debugPrint('Clearing away $key, whose tab was closed.');
      ({Uri homeserver, String token})? session;
      var end = _End.over;
      try {
        session = await _storedSession(key, encryptionAvailable);
      } catch (error) {
        // Not known whether it holds a session: kept for another try, for
        // a while ([_keepForRetries]), rather than deleted with a token
        // nobody could end the session with any more.
        debugPrint('Reading the session of $key failed: $error');
        if (_keepForAnotherTry(key)) return;
        session = null;
        end = _End.failed;
      }
      // Building the client gives the lock back when the store does not
      // open. Nothing is deleted then unless it can be taken again: another
      // tab may have the account open by now.
      if (!accountLocks.holds(key) && !await accountLocks.tryAcquire(key)) {
        return;
      }
      // The tab that closed asked for this already; it may not have arrived
      // (offline, a crash, or no session worker). The database goes only
      // once the session is over, as the session worker has it: otherwise
      // the next start tries again, for a while ([_keepForRetries]).
      if (session != null) {
        end = await _endSession(session);
        if (end == _End.failed && _keepForAnotherTry(key)) return;
      }
      final clientName = accountClientName(key);
      if (end == _End.over) {
        // The session worker may have been here first, and left word.
        await pushSessionCleared(await _appContainer.future, key, clientName);
      } else {
        await abandonPush(await _appContainer.future, key);
      }
      await deleteBrowserDatabase(clientName);
      removeBrowserValues(browserValuesPrefix(clientName));
      if (userId != null) await deleteAccountSettings(prefs, userId);
      if (accounts.byKey(key) != null) {
        await (await _appRegistry.future).remove(key);
      }
      writeBrowserValue(_stayKey(key), null);
      writeBrowserValue(_leavingKey(key), null);
      writeBrowserValue(_failedKey(key), null);
      if (readReplacedSessions(prefs).containsKey(key)) {
        await changeReplacedSessions(prefs, (all) => all.remove(key));
      }
    } finally {
      await accountLocks.release(key);
    }
  }

  // In the background: the logouts wait on the network, the app does not.
  // Each account is under its lock meanwhile, and none that does not stay
  // is one a start opens (`canSwitchTo`). Once the app is up, so that the
  // entries go through its list, which this tab shows and which writes in
  // turn.
  unawaited(() async {
    try {
      await _appRegistry.future;
      // The list as it is now, before each: other tabs go on meanwhile (an
      // account added there is listed by now, one cleared there is gone).
      Future<AccountsState> now() async {
        await reloadPrefs(prefs);
        return readAccounts(prefs);
      }

      for (final key in [
        for (final entry in accounts.entries) entry.storageKey,
      ]) {
        final entry = (await now()).byKey(key);
        if (entry != null) await clearAway(key, entry.userId);
      }
      // Stores in no list: an account being added when its tab closed, or
      // an empty one a tab started on and left. Only those not to stay.
      for (final name in databases ?? const <String>[]) {
        final key = storageKeyForClientName(name);
        if (key == null || (await now()).byKey(key) != null) continue;
        if (key == tabAccount()) continue;
        // Its room keys still have to go to the session that replaced it.
        final owner = readReplacedSessions(prefs)[key];
        if (owner != null && (await now()).byUserId(owner) != null) continue;
        await clearAway(key, null, listed: false);
      }
      // Replaced sessions the session worker has ended while no tab was open.
      for (final key in readReplacedSessions(prefs).keys) {
        if (databases?.contains(accountClientName(key)) ?? true) continue;
        removeBrowserValues(browserValuesPrefix(accountClientName(key)));
        await changeReplacedSessions(prefs, (all) => all.remove(key));
        writeBrowserValue(_stayKey(key), null);
      }
      // Media whose database is gone, but which the browser failed to
      // delete with it. No lock: an account keeps media only once it has a
      // database, so the names in this order never include one in use.
      // Only names of ours: another app on the same host may have caches too.
      final media = [
        for (final name in await browserMediaCacheNames())
          if (storageKeyForClientName(name) != null) name,
      ];
      final left = media.isEmpty ? null : await browserDatabaseNames();
      if (left != null) {
        for (final name in media) {
          if (!left.contains(name)) await deleteBrowserMediaCache(name);
        }
      }
    } catch (error) {
      debugPrint('Clearing away closed tabs\' accounts failed: $error');
    }
  }());
}

/// How ending a session went.
enum _End {
  /// Ended, or no longer valid.
  over,

  /// Only the token ran out, so that nothing here can end the session any
  /// more. It goes on at the homeserver, and with it its pushes.
  expired,
  failed,
}

/// Ends [session] at its homeserver.
Future<_End> _endSession(({Uri homeserver, String token}) session) async {
  try {
    final response = await http
        .post(
          logoutUrl(session.homeserver),
          headers: {'Authorization': 'Bearer ${session.token}'},
        )
        .timeout(const Duration(seconds: 8));
    final ok = response.statusCode >= 200 && response.statusCode < 300;
    if (ok) return _End.over;
    if (response.statusCode != 401) return _End.failed;
    return isSoftLogout(response.body) ? _End.expired : _End.over;
  } catch (error) {
    debugPrint('Ending a session failed: $error');
    return _End.failed;
  }
}

/// Takes the lock of the account a reloaded tab is starting on, which the
/// page before may still hold for a moment. `main` finds it held already.
Future<bool> _takeOwnLock(String storageKey) async {
  for (var attempt = 0; attempt < 50; attempt++) {
    if (await accountLocks.tryAcquire(storageKey)) return true;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  return false;
}

/// The homeserver and token stored for [storageKey]'s account, read straight
/// from its database, or null when it holds none. Throws when it cannot be
/// read. The lock stays taken.
Future<({Uri homeserver, String token})?> _storedSession(
  String storageKey,
  bool encryptionAvailable,
) async {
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
}

/// The app's account list, once the app is up.
final _appRegistry = Completer<AccountRegistry>();

/// The app's providers, known at the same time.
final _appContainer = Completer<ProviderContainer>();

/// The account on screen, for the moment the tab closes.
ActiveClient? _onScreen;

/// Accounts being added ("Add account") that are signed in but not on
/// screen yet: in no list, so only a closing tab can take them along.
final _adding = <String, Client>{};

/// Accounts this tab switched away from and is ending (`_endAccount`): not
/// to be switched back to meanwhile.
final _ending = <String>{};

/// The sessions of accounts this tab switched away from that it has not
/// logged out yet: should the tab close first, it hands them over too.
final _toEnd = <String, LeftSession>{};

/// The sessions a new sign-in in this tab replaced. The app ends each once
/// its room keys have moved; should the tab close first, it hands them over
/// if the account goes with it.
final _replaced = <String, LeftSession>{};

SharedPreferences? _prefs;

/// The sessions [storageKey]'s account replaced that are not ended yet.
List<String> _replacedBy(String? storageKey) {
  final prefs = _prefs;
  if (prefs == null || storageKey == null) return const [];
  final userId = readAccounts(prefs).byKey(storageKey)?.userId;
  return [
    for (final MapEntry(:key, :value) in readReplacedSessions(prefs).entries)
      if (value == userId) key,
  ];
}

/// The databases a tab with [storageKey]'s account needs: a reloaded one
/// still has to move the room keys of the sessions it replaced.
List<String> _databasesOf(String storageKey) => [
  accountClientName(storageKey),
  for (final key in _replacedBy(storageKey)) accountClientName(key),
];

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
  _prefs = ref.read(prefsProvider);
  final wasReplaced =
      previous != null &&
      readReplacedSessions(_prefs!).containsKey(previous.storageKey);
  if (wasReplaced && previous.storageKey != active.storageKey) {
    if (_sessionOf(previous.client) case final session?) {
      _replaced[previous.storageKey] = session;
    }
  }
  // An account that does not stay lives only while it is on screen: the tab
  // switched away from it, so it ends here as it would with the tab.
  if (previous != null &&
      previous.storageKey != active.storageKey &&
      !staysLoggedIn(previous.storageKey) &&
      // Signed in again: the new session takes its room keys and ends it.
      !wasReplaced) {
    final registry = ref.read(accountRegistryProvider.notifier);
    final prefs = ref.read(prefsProvider);
    final sessions = {
      previous.storageKey: _sessionOf(previous.client),
      // The sessions it replaced go with it. One replaced before the tab was
      // reloaded is for the next start to clear.
      for (final key in _replacedBy(previous.storageKey))
        if (_replaced[key] case final session? when key != active.storageKey)
          key: session,
    };
    for (final MapEntry(key: storageKey, value: session) in sessions.entries) {
      _ending.add(storageKey);
      if (session != null) _toEnd[storageKey] = session;
      unawaited(
        _endAccount(
          storageKey,
          session,
          registry,
          prefs,
        ).whenComplete(() => _ending.remove(storageKey)),
      );
    }
  }
  _adding.remove(active.storageKey);
  _onScreen = active;
  writeTabValue(_tabMarker, active.storageKey);
  announceOpenDatabases();
  // Ended by the session worker after another tab closed: gone from this
  // tab's list too.
  final registry = ref.read(accountRegistryProvider.notifier);
  if (!_appRegistry.isCompleted) {
    _appRegistry.complete(registry);
    _appContainer.complete(ref.container);
  }
  final prefs = ref.read(prefsProvider);
  _gone = (database, expired) {
    final key = storageKeyForClientName(database);
    if (key == null) return;
    // On screen here: a reload that came back after the worker had given up
    // on it. Its session is over: signed out of as by hand, so that nothing
    // of it is left for whoever signs in next.
    if (key == _onScreen?.storageKey) {
      unawaited(ref.read(pushBrowserProvider)?.takeExpired(database));
      unawaited(ref.read(accountActionsProvider.notifier).signOutActive());
      return;
    }
    removeBrowserValues(browserValuesPrefix(database));
    unawaited(
      pushSessionCleared(
        ref.container,
        key,
        database,
        expired: expired,
      ).whenComplete(() => _forget(key, registry, prefs)),
    );
  };
});

/// Ends an account the tab switched away from: logs it out, without waiting,
/// and deletes its database, values and settings, and its entry.
Future<void> _endAccount(
  String storageKey,
  LeftSession? session,
  AccountRegistry registry,
  SharedPreferences prefs,
) async {
  // The switch is still closing the account's client, under its lock: it
  // goes only once that is done, however long that takes. Should the tab
  // close first, its session goes to the session worker ([_toEnd]).
  while (accountLocks.holds(storageKey)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  // Another tab may have it by now: then it is that tab's, and nothing here
  // touches it, nor does this tab hand it over as it closes. (Nor if this
  // tab has it on screen again, which [_ending] keeps from happening.)
  if (accountLocks.holds(storageKey) ||
      _onScreen?.storageKey == storageKey ||
      !await accountLocks.tryAcquire(storageKey)) {
    _toEnd.remove(storageKey);
    return;
  }
  try {
    // The database goes only once the session is over. Otherwise the
    // account stays, out of reach of this tab (`canSwitchTo`): closing the
    // tab hands it to the session worker ([_toEnd]), and the next start
    // tries again too, for a while ([_keepForRetries]).
    final end = session == null
        ? _End.over
        : await _endSession((
            homeserver: session.homeserver,
            token: session.token,
          ));
    if (end == _End.failed && _keepForAnotherTry(storageKey)) return;
    if (end == _End.over) {
      pushSessionEnded(await _appContainer.future, storageKey);
    } else {
      await abandonPush(await _appContainer.future, storageKey);
    }
    _toEnd.remove(storageKey);
    final clientName = accountClientName(storageKey);
    await deleteBrowserDatabase(clientName);
    removeBrowserValues(browserValuesPrefix(clientName));
    await _forget(storageKey, registry, prefs);
  } finally {
    await accountLocks.release(storageKey);
  }
}

/// Removes [storageKey]'s entry and settings from the list as it is stored
/// now (another tab may have changed it), and then its choice, without
/// which an account counts as one that stays.
Future<void> _forget(
  String storageKey,
  AccountRegistry registry,
  SharedPreferences prefs,
) async {
  try {
    await changeReplacedSessions(prefs, (all) => all.remove(storageKey));
    final entry = readAccounts(prefs).byKey(storageKey);
    if (entry != null) await deleteAccountSettings(prefs, entry.userId);
    await registry.remove(storageKey);
  } catch (error) {
    debugPrint('Could not forget $storageKey: $error');
    return;
  }
  writeBrowserValue(_stayKey(storageKey), null);
  writeBrowserValue(_leavingKey(storageKey), null);
  writeBrowserValue(_failedKey(storageKey), null);
}

LeftSession? _sessionOf(Client client) {
  final homeserver = client.homeserver;
  final token = client.accessToken;
  if (homeserver == null || token == null) return null;
  return (homeserver: homeserver, token: token, database: client.clientName);
}

/// What a tab does as it goes away, for the accounts that go with it: the
/// one on screen and any being added, unless they stay logged in. (One it
/// showed before ended when it left the screen.)
///
/// The values of the one on screen move into the tab's own storage, which a
/// reload finds and a closed tab takes along. The sessions go to the session
/// worker (`web/session_worker.js`), which ends each and deletes its
/// database unless a page of the site has that account open in time: the
/// reloaded tab, or another one.
///
/// That goes for a reload the page asked for itself ([reload]) too: should
/// the tab close before the reloaded page starts, the worker still ends
/// them.
///
/// A tab closed while the app is still starting, before its account's
/// session is loaded, hands nothing over: the next start clears that account
/// away, as after a crash.
///
/// Without the worker, the one on screen and those being added end here and
/// now, unless the page asked for the reload; a reload from the browser
/// looks the same as closing then. The database of the one on screen stays
/// for the next start to clear, which ends the session again should this
/// request not get through.
void _leave({required bool reload}) {
  final now = '${DateTime.now().millisecondsSinceEpoch}';
  writeTabValue(_leftAt, now);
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
    // Until the reloaded page has it, or the worker has settled it, no other
    // tab opens or clears it.
    writeBrowserValue(_leavingKey(active!.storageKey), now);
  }
  final toEnd = [
    ..._toEnd.values,
    if (activeSession != null)
      for (final key in _replacedBy(active!.storageKey)) ?_replaced[key],
  ];
  final sessions = [?activeSession, ...adding, ...toEnd];
  if (sessions.isEmpty || handSessionsToWorker(sessions) || reload) return;
  writeTabValue(_tabMarker, null);
  if (active != null) writeBrowserValue(_leavingKey(active.storageKey), null);
  if (activeSession != null) {
    sendLogout(activeSession.homeserver, activeSession.token);
  }
  for (final session in adding) {
    sendLogout(session.homeserver, session.token);
    unawaited(deleteBrowserDatabase(session.database));
  }
  // Switched away from, and not ended yet: their databases are for the next
  // start to clear.
  for (final session in toEnd) {
    sendLogout(session.homeserver, session.token);
  }
}

/// A page shown again from the back-forward cache, about to load anew: what
/// [_leave] handed over may be gone already, so its account is cleared away
/// as for a closed tab rather than opened. Nothing is left on screen for the
/// reload's own [_leave] to hand over or mark again.
void _back() {
  final own = readTabValue(_tabMarker);
  if (own != null) writeBrowserValue(_leavingKey(own), null);
  writeTabValue(_tabMarker, null);
  _onScreen = null;
  _startingOn = null;
  _adding.clear();
  _toEnd.clear();
  _replaced.clear();
}
