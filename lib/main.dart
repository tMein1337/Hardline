// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'bootstrap/matrix_bootstrap.dart';
import 'bootstrap/vodozemac_bootstrap.dart';
import 'core/app_info.dart';
import 'core/providers/injected_providers.dart';
import 'core/storage/store_cipher.dart';
import 'core/storage/system_key.dart';
import 'core/util/app_log.dart';
import 'features/accounts/account_registry.dart';
import 'features/accounts/active_client.dart';
import 'features/auth/unlock_screen.dart';
import 'features/overlay/overlay_app.dart';
import 'features/settings/device_encryption.dart';
import 'features/settings/store_key_boot.dart';
import 'features/settings/system/network_prefs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // First, so a problem report has the whole start.
  AppLog.install();

  // Puts this project's own licence into the same registry Flutter fills with
  // every package's, so `showLicensePage` under Settings -> About lists
  // Hardline itself alongside what it is built from rather than quietly
  // omitting the one licence that governs the whole work.
  LicenseRegistry.addLicense(_ownLicense);

  // Loaded before runApp so the theme and the account list can be read
  // synchronously and the first frame is already correctly colored, on the
  // right account.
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

  // Which account was last in use decides which database to open. Everything
  // after this point goes through ActiveClientController.
  var storageKey = bootStorageKey(readAccounts(prefs));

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
      if (outcome.erased) storageKey = bootStorageKey(readAccounts(prefs));
    }
  }
  if (passphrase == null && keyStore != null) {
    systemKey ??= await obtainSystemKey(keyStore);
    if (systemKey != null) {
      final paths = [
        for (final key in {
          storageKey,
          ...readAccounts(prefs).entries.map((e) => e.storageKey),
        })
          await accountStorePath(key),
      ];
      if (await encryptPlainStores(paths, systemKey)) passphrase = systemKey;
    }
  }

  final client = await buildMatrixClient(
    encryptionAvailable: encryptionAvailable,
    storageKey: storageKey,
    storePassphrase: passphrase,
  );

  runApp(
    hardlineRoot(
      prefs: prefs,
      boot: ActiveClient(client: client, storageKey: storageKey),
      encryptionAvailable: encryptionAvailable,
      passphrase: passphrase,
      systemKey: systemKey,
    ),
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
  Widget child = const HardlineApp(),
}) => ProviderScope(
  key: kAppScopeKey,
  overrides: [
    bootClientProvider.overrideWithValue(boot),
    prefsProvider.overrideWithValue(prefs),
    encryptionAvailableProvider.overrideWithValue(encryptionAvailable),
    bootPassphraseProvider.overrideWithValue(passphrase),
    bootSystemKeyProvider.overrideWithValue(systemKey),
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
