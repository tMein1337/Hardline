// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap/matrix_bootstrap.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/storage/hardline_store.dart';
import '../../core/storage/store_cipher.dart';
import '../../core/storage/system_key.dart';
import '../accounts/account_actions.dart';
import '../accounts/account_registry.dart';
import '../accounts/active_client.dart';
import '../../l10n/l10n.dart';
import 'store_key_boot.dart';

// Turning the encryption of this installation's stores on, off, and over to a
// different passphrase.
//
// There is no preference recording whether encryption is on. The stores
// themselves are the record — `storeIsEncrypted` reads the file header — and
// `main()` asks them before it asks the user for anything. A flag in
// preferences could disagree with the disk, and both ways it could disagree are
// bad: an app that will not open a store it could have opened, and an app that
// believes it is encrypting when it is not.
//
// At runtime the question is simpler still. If this session holds a passphrase,
// the stores are keyed with it; if it holds null, they are plain files.

/// The passphrase `main()` verified against the boot account's store, or null.
///
/// Injected rather than derived, for the same reason `bootClientProvider` is:
/// the answer is settled before `runApp`, by code that had to run before there
/// were providers to ask.
final bootPassphraseProvider = Provider<String?>(
  (ref) => throw StateError(
    'bootPassphraseProvider was read without an override. It must be provided '
    'in ProviderScope(overrides: [...]) in main().',
  ),
);

/// The key the system keeps for this installation's stores (see
/// `core/storage/system_key.dart`), as `main()` found or made it. Null where
/// the platform has no key store or it could not be used.
final bootSystemKeyProvider = Provider<String?>((ref) => null);

/// The system key, once known. Turning the passphrase off can create it.
class SystemKey extends Notifier<String?> {
  @override
  String? build() => ref.watch(bootSystemKeyProvider);

  void hold(String key) => state = key;
}

final systemKeyProvider = NotifierProvider<SystemKey, String?>(SystemKey.new);

/// Where the system key is kept. Overridden in tests.
final systemKeyStoreProvider = Provider<Future<SystemKeyStore?> Function()>(
  (ref) => deviceKeyStore,
);

/// The passphrase every store in this installation is currently keyed with.
///
/// Null means they are not encrypted. Lives in memory only, and deliberately:
/// the point of the feature is that the key is not on the disk it protects.
/// Anything that opens a store — an account switch, an added account, a
/// sign-out of an account that is not live — reads this first.
class DevicePassphrase extends Notifier<String?> {
  @override
  String? build() => ref.watch(bootPassphraseProvider);

  /// Only [DeviceEncryptionController] should call this, and only once every
  /// store has actually moved. Setting it otherwise would leave the app certain
  /// of a key that opens nothing.
  void hold(String? passphrase) => state = passphrase;
}

final devicePassphraseProvider = NotifierProvider<DevicePassphrase, String?>(
  DevicePassphrase.new,
);

/// Whether the stores are protected by a passphrase the user chose.
///
/// The key held for the stores is either that passphrase, the system key, or
/// null for plain files.
final deviceEncryptionEnabledProvider = Provider<bool>((ref) {
  final held = ref.watch(devicePassphraseProvider);
  return held != null && held != ref.watch(systemKeyProvider);
});

/// Whether the stores are encrypted with the system key (and no passphrase).
final storesUseSystemKeyProvider = Provider<bool>((ref) {
  final held = ref.watch(devicePassphraseProvider);
  return held != null && held == ref.watch(systemKeyProvider);
});

/// The shortest passphrase the settings pane will accept.
///
/// Picked to stop a two-character passphrase, not to imply that twelve
/// characters is a security boundary. SQLite3MultipleCiphers derives the key
/// with PBKDF2 over a per-database salt, which slows guessing down; it does not
/// make a guessable passphrase unguessable.
const kMinPassphraseLength = 12;

@immutable
class DeviceEncryptionState {
  const DeviceEncryptionState({this.busy = false, this.message, this.error});

  final bool busy;

  /// What is happening, while it is happening. Re-keying rewrites every page of
  /// every store, which on a large account takes long enough to look like a
  /// hang if nothing says otherwise.
  final String? message;
  final String? error;
}

class DeviceEncryptionController extends Notifier<DeviceEncryptionState> {
  @override
  DeviceEncryptionState build() => const DeviceEncryptionState();

  /// Encrypts every store on this device with [passphrase], from the system
  /// key or from plain files.
  Future<bool> enable(String passphrase) => _move(
    from: ref.read(devicePassphraseProvider),
    to: passphrase,
    verb: l10n.encrypting2,
  );

  /// Takes the passphrase off: the stores go back to the system key, or to
  /// plain files where the system keeps no key.
  Future<bool> disable() async {
    var key = ref.read(systemKeyProvider);
    if (key == null) {
      final store = await ref.read(systemKeyStoreProvider)();
      key = store == null ? null : await obtainSystemKey(store);
      if (key != null) ref.read(systemKeyProvider.notifier).hold(key);
    }
    return _move(
      from: ref.read(devicePassphraseProvider),
      to: key,
      verb: l10n.decrypting,
    );
  }

  /// Re-keys every store from the current passphrase to [passphrase].
  Future<bool> changePassphrase(String passphrase) => _move(
    from: ref.read(devicePassphraseProvider),
    to: passphrase,
    verb: l10n.changingPassphrase,
  );

  void dismissError() =>
      state = DeviceEncryptionState(busy: state.busy, message: state.message);

  /// Moves every store from one key to another.
  ///
  /// The live account is re-keyed through the connection the SDK is already
  /// using: `PRAGMA rekey` rewrites the file underneath a connection that stays
  /// open, so nothing is closed and no client is rebuilt. The others are
  /// opened, moved and closed one at a time.
  ///
  /// **Every store moves or none does.** A half-done change is the worst
  /// outcome available here — the app would hold one passphrase while some
  /// accounts were still on the other, and nobody would find out until they
  /// switched to one of those and met a store it could not open. So a run that
  /// fails part-way puts the finished ones back before reporting.
  Future<bool> _move({
    required String? from,
    required String? to,
    required String verb,
  }) async {
    if (state.busy) return false;

    final active = ref.read(activeClientProvider);
    final store = active.client.database;
    if (store is! HardlineStore) {
      state = DeviceEncryptionState(error: l10n.accountNotStoreHardline);
      return false;
    }

    // Before the first wait, in which a second run could start.
    state = DeviceEncryptionState(busy: true, message: l10n.verbStore(verb));
    return ref
        .read(accountActionsProvider.notifier)
        .whileNoneEnds(
          () => _moveAll(active, store, from: from, to: to, verb: verb),
        );
  }

  Future<bool> _moveAll(
    ActiveClient active,
    HardlineStore store, {
    required String? from,
    required String? to,
    required String verb,
  }) async {
    // The registry is the list of accounts, but the live one is not always in
    // it: a first-ever launch runs on the default storage key before anything
    // has been registered.
    final keys = <String>{
      active.storageKey,
      ...ref.read(accountRegistryProvider).entries.map((e) => e.storageKey),
      ...await replacedStores(ref.read(prefsProvider), from),
    };

    if (keys.length > 1) {
      state = DeviceEncryptionState(
        busy: true,
        message: '$verb ${keys.length} stores…',
      );
    }

    // Every other store is re-keyed through a file handle of its own, which
    // must not happen under a window that has it open. Holding the locks for
    // the whole run also keeps a new window from opening one half-way.
    final others = keys.where((k) => k != active.storageKey).toList();
    final locked = await accountLocks.tryAcquireAll(others);
    if (locked == null) {
      state = DeviceEncryptionState(error: l10n.closeOtherWindowsFirst);
      return false;
    }

    final moved = <String>[];
    try {
      await rekeyOpenStore(store.connection, to);
      moved.add(active.storageKey);

      for (final key in others) {
        await rekeyStoreAt(
          path: await accountStorePath(key),
          from: from,
          to: to,
        );
        moved.add(key);
      }

      ref.read(devicePassphraseProvider.notifier).hold(to);
      state = const DeviceEncryptionState();
      return true;
    } catch (error, stack) {
      debugPrint('Re-keying the stores failed: $error\n$stack');
      await _rollBack(moved, store, from: from, to: to);
      state = DeviceEncryptionState(error: _describe(error));
      return false;
    } finally {
      await accountLocks.releaseAll(locked);
    }
  }

  /// Puts the stores that did move back where they came from.
  ///
  /// Best-effort by necessity: if this fails too, the disk is in a state no
  /// amount of further writing will improve. It is logged rather than thrown so
  /// that what reaches the user is the failure they caused, not the one it
  /// caused in turn.
  Future<void> _rollBack(
    List<String> moved,
    HardlineStore store, {
    required String? from,
    required String? to,
  }) async {
    final activeKey = ref.read(activeClientProvider).storageKey;
    for (final key in moved) {
      try {
        if (key == activeKey) {
          await rekeyOpenStore(store.connection, from);
        } else {
          await rekeyStoreAt(
            path: await accountStorePath(key),
            from: to,
            to: from,
          );
        }
      } catch (error) {
        debugPrint('Could not put $key back: $error');
      }
    }
  }

  String _describe(Object error) => switch (error) {
    StoreCipherUnavailable() => l10n.buildHardlineHasNo,
    WrongStorePassphrase() => l10n.oneAccountsDeviceDifferent,
    _ => l10n.couldNotChangeHow(error),
  };
}

final deviceEncryptionProvider =
    NotifierProvider<DeviceEncryptionController, DeviceEncryptionState>(
      DeviceEncryptionController.new,
    );
