// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/storage/reload_prefs.dart';
import '../../bootstrap/matrix_bootstrap.dart';
import '../auth/login_controller.dart';
import '../notifications/web_push.dart';
import '../settings/device_encryption.dart';
import '../settings/encryption/room_keys.dart';
import '../settings/sync/settings_sync.dart';
import '../settings/sync/sync_store.dart';
import '../shell/selection_providers.dart';
import '../voice/call_controller_provider.dart';
import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';
import '../../core/matrix/key_backup.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/storage/account_values.dart';
import 'account_entry.dart';
import 'account_settings_store.dart';
import 'account_registry.dart';
import 'account_windows.dart';
import 'active_client.dart';
import 'browser_session.dart';
import '../../l10n/l10n.dart';

/// How long a call teardown may hold up an account switch.
///
/// Bounded for the same reason the exit hook is: a hung network must never
/// leave someone stuck. Losing the race only means our membership expires on
/// its own instead of being withdrawn.
const _leaveTimeout = Duration(seconds: 3);

/// A client that has been built for an account that does not exist yet.
///
/// Adding an account needs somewhere to log in *to* before anything is known
/// about the user, so the database is created first and only becomes a
/// registered account once the login succeeds.
@immutable
class PendingLogin {
  const PendingLogin({required this.client, required this.storageKey});

  final Client client;
  final String storageKey;
}

/// How signing out went.
enum SignOutResult {
  done,

  /// The settings were to be kept and could not be encrypted, perhaps for now.
  /// Nothing was deleted.
  settingsNotKept,

  /// As [settingsNotKept], and for good: the session was ended elsewhere, and
  /// nothing can be stored on the homeserver with it.
  sessionOver,
}

@immutable
class AccountActionState {
  const AccountActionState({
    this.busy = false,
    this.keepsClient = false,
    this.message,
    this.error,
  });

  /// Blocks the shell and shows a splash. Switching accounts tears down every
  /// provider that reads the client; letting the user click during that is
  /// asking for a request against a disposed client.
  final bool busy;

  /// Busy with another account than the one shown, which stays as it is:
  /// signing out one that is not open.
  final bool keepsClient;

  /// Whether the account shown is being swapped, emptied or replaced.
  bool get swapping => busy && !keepsClient;

  /// What is happening, for the splash.
  final String? message;

  final String? error;

  AccountActionState copyWith({
    bool? busy,
    bool? keepsClient,
    String? message,
    String? error,
    bool clearError = false,
  }) => AccountActionState(
    busy: busy ?? this.busy,
    keepsClient: keepsClient ?? this.keepsClient,
    message: message ?? this.message,
    error: clearError ? null : error ?? this.error,
  );
}

/// Everything that changes *which* account is signed in.
///
/// Sits above `ActiveClientController` rather than inside it because these
/// operations have to touch things the client layer must not know about — the
/// live call, the room selection, the registry. Keeping the controller ignorant
/// of them is what stops it from becoming the place every feature reaches into.
class AccountActions extends Notifier<AccountActionState> {
  @override
  AccountActionState build() => const AccountActionState();

  /// Opens another remembered account.
  Future<void> switchTo(String storageKey) async {
    if (state.busy) return;
    final target = ref.read(accountRegistryProvider).byKey(storageKey);
    if (target == null) return;
    if (ref.read(activeClientProvider).storageKey == storageKey) return;
    // In a browser, an account that does not stay lives only in the tab it
    // is on screen in (`browser_session.dart`): one this tab is not on is
    // another tab's, or being ended.
    if (kIsWeb && !canSwitchTo(storageKey)) return;
    // Another tab may have cleared it away since this one read the list.
    if (kIsWeb) {
      final prefs = ref.read(prefsProvider);
      await reloadPrefs(prefs);
      if (readAccounts(prefs).byKey(storageKey) == null) {
        await ref.read(accountRegistryProvider.notifier).remove(storageKey);
        return;
      }
      // Another switch may have started meanwhile.
      if (state.busy) return;
    }
    // A window opened for one account stays on it: switching would leave that
    // account without a window and might open one that another window has.
    if (ref.read(isAccountWindowProvider)) return;

    state = AccountActionState(
      busy: true,
      message: l10n.openingLabel(target.label),
    );
    try {
      await _leaveCall();
      await _sendSettings();
      await ref.read(activeClientProvider.notifier).swapTo(storageKey);
      await ref.read(accountRegistryProvider.notifier).setActive(storageKey);
      _resetSelection();
      state = const AccountActionState();
    } catch (error) {
      // The swap either happened completely or not at all, so there is a
      // working account either way — this only has to be reportable.
      state = AccountActionState(error: describeAuthError(error));
    }
  }

  /// Creates the database an added account will live in, and returns a client
  /// pointed at it for the login screen to use.
  ///
  /// Not initialised: a fresh database has no session to restore, and `login()`
  /// runs `init()` itself.
  Future<PendingLogin> beginAddAccount() async {
    final storageKey = generateStorageKey();
    final client = await buildMatrixClient(
      encryptionAvailable: ref.read(encryptionAvailableProvider),
      storageKey: storageKey,
      // A store created while this device is encrypted is created encrypted.
      // There is no moment where the new account's database exists in the clear
      // and is tidied up afterwards.
      storePassphrase: ref.read(devicePassphraseProvider),
    );
    return PendingLogin(client: client, storageKey: storageKey);
  }

  /// Throws away a login that was started and abandoned.
  ///
  /// Deleting the storage matters: an abandoned attempt otherwise leaves an
  /// orphan database behind on every cancelled "Add account".
  Future<void> cancelAddAccount(PendingLogin pending) async {
    await disposeAccountClient(pending.client, pending.storageKey);
    await deleteAccountStorage(pending.storageKey);
  }

  /// Promotes a successful "Add account" login to the live account.
  ///
  /// Returns whether [pending] became the live account. When it did not, the
  /// caller still owns it and must [cancelAddAccount] it; when it did, it must
  /// not, even if a later step failed — that would dispose the live client.
  Future<bool> completeAddAccount(PendingLogin pending) async {
    final userId = pending.client.userID;
    if (userId == null) return false;

    // Signing in again to an account that is already listed replaces it (see
    // `AccountRegistry.upsert`). The old session has to be ended here, or its
    // token and encryption keys would stay on disk with no row pointing at
    // them, and the device would stay signed in on the homeserver.
    final replaced = _rowsReplacedBy(pending.storageKey, userId);
    // ...which cannot happen while another window has it open: its row would
    // be overwritten but its session left running there. Refused instead, as
    // opening that account here would be.
    if (await _isAnyOpenElsewhere(replaced)) {
      state = AccountActionState(error: l10n.accountOpenInAnotherWindow);
      await _signOutAbandoned(pending);
      return false;
    }

    state = AccountActionState(busy: true, message: l10n.signing);
    try {
      await _leaveCall();
      await _sendSettings();
      // Before its row goes: whatever happens next, it is ended some time.
      if (replaced.isNotEmpty) await _noteReplaced(replaced);
      await ref
          .read(accountRegistryProvider.notifier)
          .upsert(
            AccountEntry(
              storageKey: pending.storageKey,
              userId: userId,
              homeserver: pending.client.homeserver?.host ?? '',
            ),
          );
      await ref
          .read(activeClientProvider.notifier)
          .adopt(pending.client, pending.storageKey);
      await ref
          .read(accountRegistryProvider.notifier)
          .setActive(pending.storageKey);
      _resetSelection();
      if (replaced.isNotEmpty) await _endReplaced(userId);
      state = const AccountActionState();
      return true;
    } catch (error) {
      state = AccountActionState(error: describeAuthError(error));
      final adopted = identical(
        ref.read(activeClientProvider).client,
        pending.client,
      );
      if (!adopted) {
        // The caller throws the database away, so the list must not point at
        // it: put back the row it replaced, or drop the one it added.
        try {
          final registry = ref.read(accountRegistryProvider.notifier);
          if (replaced.isNotEmpty) {
            // The list has one row per person now: the session on screen, if
            // it is one of them. Any others stay noted.
            final live = ref.read(activeClientProvider).storageKey;
            final row = replaced.firstWhere(
              (e) => e.storageKey == live,
              orElse: () => replaced.first,
            );
            await registry.upsert(row);
            await _changeReplaced((all) => all.remove(row.storageKey));
          } else {
            await registry.remove(pending.storageKey);
          }
        } catch (error) {
          debugPrint('Could not restore the account list: $error');
        }
        await _signOutAbandoned(pending);
      }
      return adopted;
    }
  }

  /// Signs a login the caller is about to throw away out on the homeserver,
  /// so it does not stay behind there as a stray device. Best effort.
  Future<void> _signOutAbandoned(PendingLogin pending) async {
    try {
      await pending.client.logout();
    } catch (error) {
      debugPrint('Could not sign the abandoned login out: $error');
    }
  }

  /// The sessions tried in this run of the app, see [_endReplaced].
  final _tried = <String>{};

  /// The rows of [userId] that `AccountRegistry.upsert` drops for the session
  /// under [storageKey]. Older versions could list the same person twice.
  List<AccountEntry> _rowsReplacedBy(String storageKey, String userId) => [
    for (final entry in ref.read(accountRegistryProvider).entries)
      if (entry.userId == userId && entry.storageKey != storageKey) entry,
  ];

  Future<bool> _isAnyOpenElsewhere(List<AccountEntry> entries) async {
    for (final entry in entries) {
      if (await accountLocks.isOpenElsewhere(entry.storageKey)) return true;
    }
    return false;
  }

  /// Remembers [replaced] when no row points to them any more.
  Future<void> _noteReplaced(List<AccountEntry> replaced) => _changeReplaced(
    (all) => all.addAll({for (final e in replaced) e.storageKey: e.userId}),
  );

  Map<String, String> get _replaced =>
      readReplacedSessions(ref.read(prefsProvider));

  Future<void> _changeReplaced(void Function(Map<String, String>) change) =>
      changeReplacedSessions(ref.read(prefsProvider), change);

  /// The last round of [_endReplaced], so that no two open the same store.
  Future<void> _ending = Future.value();

  /// Runs [work] while no replaced session has its store open.
  Future<T> whileNoneEnds<T>(Future<T> Function() work) {
    final done = _ending.then((_) => work());
    _ending = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// Ends the replaced sessions of [userId], the live account, on the
  /// homeserver, and deletes what is stored of them.
  ///
  /// The room keys that are not backed up go to the live session. Should that
  /// fail, the old one stays until the next start: nobody was asked about
  /// losing them.
  Future<void> _endReplaced(String userId) {
    // Another account may be opened meanwhile.
    final live = ref.read(activeClientProvider);
    return _gather(live.client, live.storageKey, userId);
  }

  /// Before [client], stored under [storageKey], is signed out: hands it the
  /// room keys of the sessions it replaced, so that they are asked about too.
  /// False when some did not get there. Null when there are none.
  Future<bool>? gatherKeys(Client client, String storageKey) {
    final userId = ref.read(accountRegistryProvider).byKey(storageKey)?.userId;
    if (userId == null || !_replaced.containsValue(userId)) return null;
    return _gather(
      client,
      storageKey,
      userId,
      again: true,
    ).then((_) => !_replaced.containsValue(userId));
  }

  Future<void> _gather(
    Client live,
    String liveKey,
    String userId, {
    bool again = false,
  }) => _ending = _ending
      .then((_) async {
        for (final MapEntry(key: storageKey, value: owner)
            in _replaced.entries) {
          if (owner != userId || storageKey == liveKey) continue;
          if (_tried.contains(storageKey) && !again) continue;
          // The app may still be closing it: two clients must not have one
          // store open. Left for the next time if that takes too long.
          if (!await _isClosed(storageKey)) continue;
          // Ended meanwhile with an account the tab switched away from.
          if (!_replaced.containsKey(storageKey)) continue;
          _tried.add(storageKey);
          final ended = await _endSession(
            storageKey,
            userId,
            // The live session backs them up from there.
            saveKeys: (from) =>
                moveRoomKeys(from: from, to: live, userId: userId),
          );
          if (ended) await _forgetReplaced(storageKey);
        }
      })
      .catchError((Object error) {
        debugPrint('Could not end the replaced sessions of $userId: $error');
      });

  /// Waits a moment for this window to give [storageKey]'s store free.
  Future<bool> _isClosed(String storageKey) async {
    for (var i = 0; accountLocks.holds(storageKey); i++) {
      if (i == 100) return false;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return true;
  }

  /// Signing [userId] out ends the replaced sessions with it, whatever is
  /// left in them after [gatherKeys]: nothing that can still sign in may stay
  /// behind.
  Future<void> _dropReplaced(String? userId) async {
    await _ending;
    for (final MapEntry(key: storageKey, value: owner) in _replaced.entries) {
      if (owner != userId) continue;
      await _isClosed(storageKey);
      final ended = await _endSession(
        storageKey,
        owner,
        saveKeys: (_) async => true,
      );
      // It could not even be opened, and goes all the same.
      if (!ended) await abandonPush(ref.container, storageKey);
      await _forgetReplaced(storageKey);
    }
  }

  Future<void> _forgetReplaced(String storageKey) async {
    await deleteAccountStorage(storageKey);
    await _changeReplaced((all) => all.remove(storageKey));
  }

  /// Signs the session under [storageKey] out, unless [saveKeys] fails.
  Future<bool> _endSession(
    String storageKey,
    String userId, {
    required Future<bool> Function(DatabaseApi store) saveKeys,
  }) async {
    final Client client;
    try {
      client = await buildMatrixClient(
        encryptionAvailable: ref.read(encryptionAvailableProvider),
        storageKey: storageKey,
        storePassphrase: ref.read(devicePassphraseProvider),
      );
    } catch (error) {
      debugPrint('Could not open the old session of $userId: $error');
      return false;
    }
    var saved = false;
    PushSession? session;
    try {
      // Before it starts: the SDK empties the store of a session that turns
      // out to have ended.
      if (!await saveKeys(client.database)) return false;
      try {
        await client.init(waitForFirstSync: false);
      } catch (error) {
        debugPrint('Could not start the old session of $userId: $error');
      }
      session = pushSessionOf(client);
      // Those that came with starting.
      saved = await saveKeys(client.database);
      if (saved) {
        await client.logout();
        pushSessionEnded(ref.container, storageKey);
      }
    } catch (error) {
      debugPrint('Could not end the old session of $userId: $error');
      // Not saved, it stays and is tried again.
      if (saved) await abandonPush(ref.container, storageKey, error, session);
    } finally {
      await disposeAccountClient(client, storageKey);
    }
    return saved;
  }

  /// Registers the session the app booted with.
  ///
  /// Needed for two cases that both look like "logged in but not listed": an
  /// installation that predates the account list, and the very first login,
  /// which happens on the boot client rather than through [completeAddAccount].
  Future<void> adoptCurrentSession({
    String? displayName,
    String? avatarUrl,
  }) async {
    final active = ref.read(activeClientProvider);
    final userId = active.client.userID;
    if (userId == null) return;

    final registry = ref.read(accountRegistryProvider);
    final existing = registry.byKey(active.storageKey);

    // Listed already, with a session of its own: this one replaces it, as in
    // [completeAddAccount], and is refused as there when a window has it open.
    // Not when this session has a row already: older versions could list the
    // same person twice.
    final replaced = existing?.userId == userId
        ? const <AccountEntry>[]
        : _rowsReplacedBy(active.storageKey, userId);
    if (await _isAnyOpenElsewhere(replaced)) {
      state = AccountActionState(error: l10n.accountOpenInAnotherWindow);
      try {
        await active.client.logout();
      } catch (error) {
        debugPrint('Could not sign the second session out: $error');
      }
      return;
    }

    // The session of another account ended here, and this one took its place.
    if (existing != null && existing.userId != userId) {
      await forgetSync(ref.read(prefsProvider), existing.userId);
    }
    if (existing == null || existing.userId != userId) {
      if (replaced.isNotEmpty) await _noteReplaced(replaced);
      await ref
          .read(accountRegistryProvider.notifier)
          .upsert(
            AccountEntry(
              storageKey: active.storageKey,
              userId: userId,
              homeserver: active.client.homeserver?.host ?? '',
              displayName: displayName,
              avatarUrl: avatarUrl,
            ),
          );
      await ref
          .read(accountRegistryProvider.notifier)
          .setActive(active.storageKey);
      if (replaced.isNotEmpty) await _endReplaced(userId);
      // Nobody else would end what is left of the account that was here.
      if (existing != null && existing.userId != userId) {
        await _dropReplaced(existing.userId);
      }
      return;
    }

    await ref
        .read(accountRegistryProvider.notifier)
        .refreshProfile(
          active.storageKey,
          displayName: displayName,
          avatarUrl: avatarUrl,
        );
    // Those that could not be ended before.
    await _endReplaced(userId);
  }

  /// Signs out of the account currently open.
  ///
  /// When another account remains, the app moves to it rather than dropping to
  /// the login screen — being signed out of one of several accounts should not
  /// look like being signed out altogether.
  ///
  /// [keepSettings]: the account's settings on this computer stay, encrypted
  /// (see `sealAccountSettings`); otherwise they are deleted. Unless the
  /// result is [SignOutResult.done], the account is still signed in then, with
  /// all of them.
  ///
  /// [keysConfirmed]: the room keys are backed up, or the user goes on without
  /// (see `confirmKeysFrom`), so there is no need to wait for the backup.
  ///
  /// [storageKey]: the account that was asked about, should another be open
  /// by now.
  Future<SignOutResult> signOutActive({
    bool keepSettings = false,
    bool keysConfirmed = false,
    String? storageKey,
  }) async {
    if (state.busy) return SignOutResult.done;
    final active = ref.read(activeClientProvider);
    if (storageKey != null && active.storageKey != storageKey) {
      return SignOutResult.done;
    }
    // The client forgets who it was when the server has ended the session.
    final userId =
        ref.read(accountRegistryProvider).byKey(active.storageKey)?.userId ??
        active.client.userID;
    final remaining = [
      for (final entry in ref.read(accountRegistryProvider).entries)
        if (entry.storageKey != active.storageKey) entry,
    ];

    state = AccountActionState(
      busy: true,
      keepsClient: true,
      message: l10n.signingOut,
    );
    try {
      // First: what comes next can take a while, and hides the way to mute.
      try {
        await _leaveCall();
      } catch (error) {
        debugPrint('Could not leave the call: $error');
      }
      await _sendSettings();
      // Before anything is closed: all goes on when they cannot be kept.
      if (keepSettings) {
        final kept = await _sealSettings(active.client, userId);
        if (kept != SignOutResult.done) {
          state = const AccountActionState();
          return kept;
        }
      }
      state = state.copyWith(keepsClient: false);
      // After the call: push-to-talk and who is muted come from them.
      await _removeSettings(userId, keepSettings: keepSettings);
      final session = pushSessionOf(active.client);
      try {
        if (!keysConfirmed) await _backUpKeys(active.client);
        await active.client.logout();
        pushSessionEnded(ref.container, active.storageKey);
      } catch (error) {
        // logout() clears local state in a finally block even when the server
        // call fails, so the session is gone either way.
        debugPrint('Logout request failed, session cleared locally: $error');
        await abandonPush(ref.container, active.storageKey, error, session);
      }
      await _dropReplaced(userId);
      // In a browser the account's own values are beside its database, not
      // in it, so `logout()` leaves them; and the client that stays for the
      // login screen keeps the same name, which the next account would read
      // them under.
      if (kIsWeb) {
        removeBrowserValues(browserValuesPrefix(active.client.clientName));
      }
      await ref
          .read(accountRegistryProvider.notifier)
          .remove(active.storageKey);

      // A window opened for this account alone closes with it, rather than
      // moving onto an account the main window may well have open.
      if (ref.read(isAccountWindowProvider)) {
        await disposeAccountClient(active.client, active.storageKey);
        await deleteAccountStorage(active.storageKey);
        await closeAccountWindow();
        return SignOutResult.done;
      }

      // The first account no other window has open: one that is open
      // elsewhere cannot be opened here, and trying would leave this window
      // on the signed-out account with its storage still on disk.
      String? next;
      for (final entry in remaining) {
        if (kIsWeb && !canSwitchTo(entry.storageKey)) continue;
        if (!await accountLocks.isOpenElsewhere(entry.storageKey)) {
          next = entry.storageKey;
          break;
        }
      }

      if (next == null) {
        // Keep the client: `logout()` clears it but does not dispose it, and
        // the login screen needs something to sign in with. Its database is
        // already empty, so nothing of the old session is left on disk.
        _resetSelection();
        state = const AccountActionState();
        return SignOutResult.done;
      }

      await ref.read(activeClientProvider.notifier).swapTo(next);
      await ref.read(accountRegistryProvider.notifier).setActive(next);
      // Only safe now that nothing holds the file open.
      await deleteAccountStorage(active.storageKey);
      _resetSelection();
      state = const AccountActionState();
    } catch (error) {
      state = AccountActionState(error: describeAuthError(error));
    }
    return SignOutResult.done;
  }

  /// Signs out of an account that is not the live one.
  ///
  /// Its session lives in a database nothing has open, so this borrows a client
  /// long enough to send the logout — otherwise the account would disappear
  /// from this machine while remaining a live session on the homeserver, which
  /// is precisely the thing someone signing out is trying to prevent.
  ///
  /// [confirmKeys] is asked once the account is open, before anything of it
  /// is deleted; on false it stays signed in.
  ///
  /// Unless the result is [SignOutResult.done], the settings were to be kept
  /// and could not be: it is still signed in then, with all of them.
  Future<SignOutResult> signOutOther(
    String storageKey, {
    bool keepSettings = false,
    Future<bool> Function(Client client)? confirmKeys,
  }) async {
    if (state.busy) return SignOutResult.done;
    final active = ref.read(activeClientProvider);
    if (active.storageKey == storageKey) {
      if (confirmKeys != null && !await confirmKeys(active.client)) {
        return SignOutResult.done;
      }
      return signOutActive(
        keepSettings: keepSettings,
        keysConfirmed: confirmKeys != null,
      );
    }
    final entry = ref.read(accountRegistryProvider).byKey(storageKey);
    if (entry == null) return SignOutResult.done;
    // Being logged out and deleted already (`browser_session.dart`).
    if (kIsWeb && accountIsLeaving(storageKey)) return SignOutResult.done;

    state = AccountActionState(
      busy: true,
      keepsClient: true,
      message: l10n.signingOutLabel(entry.label),
    );
    try {
      final client = await buildMatrixClient(
        encryptionAvailable: ref.read(encryptionAvailableProvider),
        storageKey: storageKey,
        storePassphrase: ref.read(devicePassphraseProvider),
      );
      // Until the answer is in, nothing may be deleted.
      var stay = confirmKeys != null;
      var kept = SignOutResult.done;
      var settled = false;
      PushSession? session;
      var removed = false;
      try {
        try {
          await client.init(waitForFirstSync: false);
        } catch (error) {
          // What is on this computer can still be saved, and is deleted below.
          debugPrint('Could not open ${entry.userId}: $error');
        }
        session = pushSessionOf(client);
        stay = confirmKeys != null && !await confirmKeys(client);
        if (stay) return SignOutResult.done;
        if (keepSettings) kept = await _sealSettings(client, entry.userId);
        settled = kept == SignOutResult.done;
        if (settled) {
          await _removeSettings(entry.userId, keepSettings: keepSettings);
          removed = true;
          if (confirmKeys == null) await _backUpKeys(client);
          await client.logout();
          pushSessionEnded(ref.container, storageKey);
        }
      } catch (error) {
        debugPrint('Remote sign-out of ${entry.userId} failed: $error');
        // Not where it stays signed in, see below.
        if (!stay && (settled || !keepSettings)) {
          await abandonPush(ref.container, storageKey, error, session);
        }
      } finally {
        await disposeAccountClient(client, storageKey);
        // Only now can the account be opened again.
        if (stay) state = const AccountActionState();
      }
      if (stay) return SignOutResult.done;
      // Nothing was encrypted, and nothing is lost yet.
      if (keepSettings && !settled) {
        state = const AccountActionState();
        // It may not have come to trying.
        return kept == SignOutResult.done
            ? SignOutResult.settingsNotKept
            : kept;
      }
      // Whatever happened above, nothing plain is left behind.
      if (!removed) {
        await _removeSettings(entry.userId, keepSettings: keepSettings);
      }

      await _dropReplaced(entry.userId);
      await ref.read(accountRegistryProvider.notifier).remove(storageKey);
      await deleteAccountStorage(storageKey);
      state = const AccountActionState();
    } catch (error) {
      state = AccountActionState(error: describeAuthError(error));
    }
    return SignOutResult.done;
  }

  /// Signing out deletes the room keys here, so the backup needs them first.
  Future<void> _backUpKeys(Client client) async {
    if (await backUpRemainingKeys(client)) return;
    debugPrint('Signing ${client.userID} out with room keys not backed up');
  }

  /// Encrypts the signing-out account's settings, unless there is no session
  /// any more or the homeserver does not take the key.
  Future<SignOutResult> _sealSettings(Client client, String? userId) async {
    if (userId == null) return SignOutResult.sessionOver;
    try {
      await sealAccountSettings(ref.read(prefsProvider), client, userId);
      return SignOutResult.done;
    } catch (error) {
      debugPrint('Could not keep the settings of $userId: $error');
      return client.accessToken == null ||
              error is MatrixException &&
                  error.error == MatrixError.M_UNKNOWN_TOKEN
          ? SignOutResult.sessionOver
          : SignOutResult.settingsNotKept;
    }
  }

  /// Removes the plain settings of the signing-out account.
  Future<void> _removeSettings(
    String? userId, {
    required bool keepSettings,
  }) async {
    if (userId == null) return;
    final prefs = ref.read(prefsProvider);
    await (keepSettings
        ? clearAccountSettings(prefs, userId)
        : deleteAccountSettings(prefs, userId));
  }

  /// Sends the last changes to the synced copy while the account is still
  /// there. Whether to go on without them was asked before: `askSignOut`,
  /// `askBeforeLeaving`.
  Future<void> _sendSettings() async {
    final userId = ref.read(clientProvider).userID;
    if (userId == null) return;
    if (StoredSync.read(ref.read(prefsProvider), userId)?.on ?? false) {
      try {
        await ref.read(settingsSyncProvider.notifier).flush();
      } catch (error) {
        debugPrint('Could not send the last settings: $error');
      }
    }
  }

  void dismissError() => state = state.copyWith(clearError: true);

  /// Withdraws the MatrixRTC membership before the client that published it
  /// goes away.
  ///
  /// This cannot be left to provider disposal: swapping the client rebuilds
  /// `callControllerProvider`, and `LiveKitCallController.dispose` only fires
  /// `unawaited(_teardown(...))` — which would race the old client's teardown
  /// and leave us advertised in a channel we are not in for hours.
  Future<void> _leaveCall() => ref
      .read(callControllerProvider)
      .leave()
      .timeout(_leaveTimeout, onTimeout: () {});

  /// Room and space selections name rooms of the account being left.
  void _resetSelection() {
    ref.invalidate(selectedRoomIdsProvider);
    ref.invalidate(selectedSpaceIdProvider);
  }
}

final accountActionsProvider =
    NotifierProvider<AccountActions, AccountActionState>(AccountActions.new);
