// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Client;
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'bootstrap/matrix_bootstrap.dart';
import 'bootstrap/vodozemac_bootstrap.dart';
import 'core/app_info.dart';
import 'core/providers/injected_providers.dart';
import 'core/providers/matrix_tick_provider.dart';
import 'core/platform/browser.dart'
    if (dart.library.js_interop) 'core/platform/browser_web.dart';
import 'core/platform/windows_exit.dart';
import 'core/storage/cross_process_prefs.dart';
import 'core/storage/store_cipher.dart';
import 'core/storage/system_key.dart';
import 'core/util/app_log.dart';
import 'features/accounts/account_entry.dart';
import 'features/accounts/account_registry.dart';
import 'features/accounts/account_window_notice.dart';
import 'features/accounts/account_windows.dart';
import 'features/accounts/active_client.dart';
import 'features/accounts/browser_session.dart';
import 'features/auth/unlock_screen.dart';
import 'features/overlay/overlay_app.dart';
import 'features/people/encryption_down.dart';
import 'features/settings/device_encryption.dart';
import 'features/settings/store_key_boot.dart';
import 'features/settings/system/network_prefs.dart';
import 'features/settings/system/window_geometry.dart';
import 'l10n/l10n.dart';

Future<void> main(List<String> args) async {
  // The overlay's engine on Linux. GTK's embedder cannot start an engine at
  // any function but `main`, so the runner starts it here with this flag
  // (linux/runner/overlay_window.cc). Before anything else: none of what
  // follows belongs in that isolate — see [runOverlayApp].
  if (args.contains(kOverlayEngineFlag)) return overlayMain();

  WidgetsFlutterBinding.ensureInitialized();
  // First, so a problem report has the whole start.
  AppLog.install();
  installWindowsExitHandler();
  // Early: a tab that is reloading tells the session worker it is back
  // before the worker ends its session (`browser_session.dart`).
  if (kIsWeb) startBrowserSession();

  // Puts this project's own licence into the same registry Flutter fills with
  // every package's, so `showLicensePage` under Settings -> About lists
  // Hardline itself alongside what it is built from rather than quietly
  // omitting the one licence that governs the whole work.
  LicenseRegistry.addLicense(_ownLicense);

  // Loaded before runApp so the theme and the account list can be read
  // synchronously and the first frame is already correctly colored, on the
  // right account.
  //
  // Through a store that re-reads the file before each write, because another
  // Hardline window may be writing it too — see `cross_process_prefs.dart`.
  installCrossProcessPrefs();
  final prefs = await SharedPreferences.getInstance();

  // Before any HTTP client exists: a client keeps the proxy it was made with.
  applyNetworkPrefs(NetworkPrefs.read(prefs));

  // Must precede client construction: the SDK only builds its encryption layer
  // if vodozemac is initialised at that point. Failure is non-fatal.
  final encryptionAvailable = await initEncryption();
  debugPrint(
    encryptionAvailable
        ? 'End-to-end encryption is available.'
        : 'End-to-end encryption is NOT available.',
  );

  // A browser has one window, no account locks, no files and no system key
  // store, so everything from here to building the client is desktop-only.
  if (kIsWeb) return _runWeb(prefs, encryptionAvailable);

  // Which account to open: the one this window was opened for with "Open in
  // new window", or else the one last in use. Everything after this point
  // goes through ActiveClientController.
  //
  // Either way the account's lock is taken here, before its store is read,
  // because another window may already have it open (`account_lock.dart`).
  final windowAccount = windowAccountFromArgs(args);
  // While the window is still hidden: it shows with the first frame, which is
  // the lock screen's when the store is locked.
  await restoreWindowGeometry(prefs, windowAccount);
  final opened = await _claimAccount(readAccounts(prefs), windowAccount);
  if (opened case _Refused(:final title, :final message)) {
    runAccountWindowNotice(prefs: prefs, title: title, message: message);
    return;
  }
  var storageKey = (opened as _Claimed).storageKey;

  // Whether this device's data is encrypted is asked of the store itself, not
  // of a setting: an encrypted SQLite file does not begin with the words
  // "SQLite format 3", and a file cannot be wrong about what it is. A
  // preference could, in either direction, and both directions are bad.
  //
  // When it is locked, the launch stops here and a lock screen runs in place of
  // the app until the passphrase opens the store — see `unlock_screen.dart`.
  //
  // Without a passphrase the stores are encrypted with a key the system keeps
  // for this user (`core/storage/system_key.dart`), which opens them without
  // asking anything. Plain stores from before are moved over to it here.
  final keyStore = await deviceKeyStore();
  var systemKey = await readSystemKey(keyStore);
  String? passphrase;
  final bootPath = await accountStorePath(storageKey);
  if (await storeIsEncrypted(bootPath)) {
    if (systemKey != null && await storeOpensWith(bootPath, systemKey)) {
      passphrase = systemKey;
    } else {
      final outcome = await runUnlockGate(prefs: prefs, storageKey: storageKey);
      passphrase = outcome.passphrase;
      // Erasing deletes the stores *and* the account list, so which account
      // to open has to be asked again. It now answers "the default one",
      // which does not exist yet, and the launch continues as a first run.
      if (outcome.erased) {
        await accountLocks.release(storageKey);
        // A window that was opened for one account has nothing left to show.
        if (windowAccount != null) return closeAccountWindow();
        storageKey = bootStorageKey(readAccounts(prefs));
      }
    }
  }
  // Every store moves to the system key at once or none does, and a store
  // another window has open is not rewritten under it. So the move is left to
  // a launch of the main window that can take every account's lock, and the
  // locks are held until it is done, so no window opens a store half-way.
  if (passphrase == null && keyStore != null && windowAccount == null) {
    final keys = {
      storageKey,
      ...readAccounts(prefs).entries.map((e) => e.storageKey),
      ...await replacedStores(prefs, null),
    };
    final locked = await accountLocks.tryAcquireAll(
      keys.where((k) => k != storageKey),
    );
    try {
      if (locked != null) systemKey ??= await obtainSystemKey(keyStore);
      if (locked != null && systemKey != null) {
        final paths = [for (final key in keys) await accountStorePath(key)];
        if (await encryptPlainStores(paths, systemKey)) passphrase = systemKey;
      }
    } finally {
      await accountLocks.releaseAll(locked ?? const []);
    }
  }

  // A store that will not open (damaged, wrong key, a disk error) must still
  // end in a window: thrown from here, nothing would ever call runApp, the
  // window would stay hidden and the process would live on holding the
  // account's lock — so no other launch could open the account either.
  final Client client;
  try {
    client = await buildMatrixClient(
      storageKey: storageKey,
      storePassphrase: passphrase,
    );
  } catch (error, stack) {
    debugPrint('Could not open the account store: $error\n$stack');
    await accountLocks.release(storageKey);
    runAccountWindowNotice(
      prefs: prefs,
      title: () => l10n.couldNotStart,
      message: () => l10n.couldNotLoadError(error),
    );
    return;
  }

  runApp(
    hardlineRoot(
      prefs: prefs,
      boot: ActiveClient(client: client, storageKey: storageKey),
      encryptionAvailable: encryptionAvailable,
      passphrase: passphrase,
      systemKey: systemKey,
      windowAccount: windowAccount,
    ),
  );
}

/// The rest of [main] in a browser: open the account last in use and run.
///
/// What the store holds there is IndexedDB's, protected by the browser and,
/// for a web app on an iPhone's home screen, by the phone's own encryption.
Future<void> _runWeb(SharedPreferences prefs, bool encryptionAvailable) async {
  // Two tabs on one account would both advance its encryption state and
  // spoil it, and only Web Locks keep them apart. A page without them (plain
  // HTTP) does not start.
  if (!browserHasLocks()) {
    runAccountWindowNotice(
      prefs: prefs,
      title: () => l10n.webNeedsHttpsTitle,
      message: () => l10n.webNeedsHttps,
    );
    return;
  }
  // Accounts that were to go when their tab closed, and whose tab is gone.
  // Should that fail (storage full, say), the app starts all the same; the
  // next start tries again.
  try {
    await clearLeftAccounts(prefs);
  } catch (error) {
    debugPrint('Clearing away closed tabs\' accounts failed: $error');
    await forgetTabAccount();
  }
  // Tabs take the place of windows: one with every account open refuses, as
  // a window would.
  final opened = await _claimAccount(readAccounts(prefs), null);
  if (opened case _Refused(:final title, :final message)) {
    runAccountWindowNotice(prefs: prefs, title: title, message: message);
    return;
  }
  final storageKey = (opened as _Claimed).storageKey;
  final Client client;
  try {
    client = await buildMatrixClient(storageKey: storageKey);
  } catch (e, s) {
    // A browser that keeps no site data (blocked, some private modes, full)
    // refuses IndexedDB; say so rather than leave a blank page.
    debugPrint('Opening the browser database failed: $e\n$s');
    runAccountWindowNotice(
      prefs: prefs,
      title: () => l10n.webNoStorageTitle,
      message: () => l10n.webNoStorage,
    );
    return;
  }
  runApp(
    hardlineRoot(
      prefs: prefs,
      boot: ActiveClient(client: client, storageKey: storageKey),
      encryptionAvailable: encryptionAvailable,
      passphrase: null,
    ),
  );
}

sealed class _Launch {}

class _Claimed extends _Launch {
  _Claimed(this.storageKey);
  final String storageKey;
}

class _Refused extends _Launch {
  _Refused(this.title, this.message);
  final String Function() title;
  final String Function() message;
}

/// Picks the account this launch opens and takes its lock.
///
/// A window opened for one account opens that one or nothing. The ordinary
/// launch prefers the account last in use and, when another window has that
/// one, the first remembered account nobody has open — rather than refusing to
/// start because a second window was left open when the first was closed.
Future<_Launch> _claimAccount(
  AccountsState accounts,
  String? windowAccount,
) async {
  if (windowAccount != null) {
    if (accounts.byKey(windowAccount) == null) {
      return _Refused(() => l10n.account, () => l10n.accountNoLongerHere);
    }
    if (!await accountLocks.tryAcquire(windowAccount)) {
      return _Refused(
        () => l10n.alreadyOpenTitle,
        () => l10n.accountOpenInAnotherWindow,
      );
    }
    return _Claimed(windowAccount);
  }

  final candidates = {
    // In a browser, the account this tab had on screen before it reloaded,
    // even one not signed in yet.
    ?(kIsWeb ? tabAccount() : null),
    bootStorageKey(accounts),
    for (final entry in accounts.entries) entry.storageKey,
  };
  var leaving = false;
  final own = kIsWeb ? tabAccount() : null;
  for (final key in candidates) {
    // In a browser: an account a closed tab handed over a moment ago, to be
    // logged out unless that tab is reloading, or any other that does not
    // stay, which lives only in its own tab (`browser_session.dart`).
    if (kIsWeb && key != own && !canSwitchTo(key)) {
      leaving = true;
      continue;
    }
    if (await accountLocks.tryAcquire(key)) return _Claimed(key);
  }
  // Then a store of its own, and the sign-in screen, rather than a refusal.
  if (leaving) {
    final key = generateStorageKey();
    if (await accountLocks.tryAcquire(key)) return _Claimed(key);
  }
  return _Refused(
    () => l10n.alreadyOpenTitle,
    () => l10n.allAccountsOpenElsewhere,
  );
}

/// The overlay window's entry point.
///
/// A **second** Flutter engine enters here, in its own isolate, hosted by the
/// layered always-on-top window in `windows/runner/overlay_window.cpp`. It
/// shares nothing with `main` above — no client, no preferences, no provider
/// container — and takes everything it draws over a message channel. See
/// `lib/features/overlay/overlay_app.dart` for why that is forced rather than
/// chosen.
///
/// The engine resolves an entry point by *name*, in the library that holds
/// `main`, which is why this is here rather than beside the code it calls. The
/// pragma is not optional: without it AOT drops the function as unreachable and
/// the overlay engine starts into nothing.
@pragma('vm:entry-point')
void overlayMain() => runOverlayApp();

/// The app's root, with everything `main()` had to settle before `runApp`.
///
/// A named builder rather than an inline tree so that a test can pump it
/// straight after the lock screen's root and prove the two can follow one
/// another — see `test/auth/launch_sequence_test.dart` and [kAppScopeKey].
@visibleForTesting
Widget hardlineRoot({
  required SharedPreferences prefs,
  required ActiveClient boot,
  required bool encryptionAvailable,
  required String? passphrase,
  String? systemKey,
  String? windowAccount,
  Widget child = const HardlineApp(),
}) => ProviderScope(
  key: kAppScopeKey,
  overrides: [
    bootClientProvider.overrideWithValue(boot),
    prefsProvider.overrideWithValue(prefs),
    encryptionAvailableProvider.overrideWith((ref) {
      if (encryptionAvailable) return true;
      if (!ref.watch(encryptionLoadedLaterProvider)) return false;
      // An account opened before that may still be without.
      ref.watch(encryptionRetryProvider);
      ref.watch(matrixTickProvider);
      final client = ref.watch(clientProvider);
      return !client.isLogged() || client.encryptionEnabled;
    }),
    bootPassphraseProvider.overrideWithValue(passphrase),
    bootSystemKeyProvider.overrideWithValue(systemKey),
    windowAccountProvider.overrideWithValue(windowAccount),
  ],
  child: child,
);

/// Reads the bundled `LICENSE` asset for the license registry.
///
/// Lazy, and a generator, because `LicenseRegistry` only drains it when
/// somebody actually opens the licence page — there is no reason for a launch
/// to pay for reading 34KB nobody has asked to see.
Stream<LicenseEntry> _ownLicense() async* {
  final text = await rootBundle.loadString('LICENSE');
  yield LicenseEntryWithLineBreaks(const [kAppName], text);
}
