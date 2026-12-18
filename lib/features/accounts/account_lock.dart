// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';

// The web build's lock is a Web Lock: one per account, across the tabs of the
// site.
import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';

/// Thrown when an account's database is already open in another Hardline
/// window.
class AccountInUseElsewhere implements Exception {
  const AccountInUseElsewhere(this.storageKey);

  final String storageKey;

  @override
  String toString() =>
      'The account "$storageKey" is already open in another Hardline window.';
}

/// One lock file per account, held for as long as this process has the
/// account's database open.
///
/// Each window of Hardline is its own process (see `account_windows.dart`),
/// and two processes on one account database would both sync, both advance the
/// Olm ratchets and both hand out one-time keys from the same table. SQLite's
/// own locking keeps the file consistent; it does not keep the encryption
/// state consistent, and the damage from that shows up later as messages
/// nobody can decrypt. So the rule "no two live clients share a storage key"
/// that `ActiveClientController` enforces inside one process is enforced here
/// across processes.
///
/// The lock is the operating system's (`LockFileEx` on Windows, `fcntl` on
/// macOS and Linux), so it goes away with the process, crash or not: a window
/// that died never leaves its account locked.
///
/// `fcntl` locks belong to the process, not to the file handle, so a second
/// handle in the same process would be granted the lock again — and closing it
/// would release the first. That is why this class keeps its own book of what
/// it holds and never opens a second handle on a lock it has.
class AccountLocks {
  AccountLocks(this._lockPathFor);

  final Future<String> Function(String storageKey) _lockPathFor;
  final Map<String, RandomAccessFile> _held = {};
  final Set<String> _heldInBrowser = {};

  /// The last operation queued on each key, so that operations on one key
  /// run one after another.
  ///
  /// Without it, [isOpenElsewhere] (polled every two seconds) could take the
  /// lock for its probe just as an account switch asks for the same key: the
  /// switch would find it "already held" and go on, and the probe would then
  /// close the only handle — leaving a database open with no lock behind it.
  final Map<String, Future<void>> _queue = {};

  Future<T> _serialized<T>(String storageKey, Future<T> Function() op) {
    final previous = _queue[storageKey] ?? Future<void>.value();
    final result = previous.then((_) => op());
    // The next operation waits for this one whether it succeeds or not.
    _queue[storageKey] = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Whether this process holds [storageKey]'s lock.
  bool holds(String storageKey) =>
      _held.containsKey(storageKey) || _heldInBrowser.contains(storageKey);

  /// Takes [storageKey]'s lock, or returns false when another process has it.
  ///
  /// Taking a lock this process already holds succeeds and changes nothing.
  Future<bool> tryAcquire(String storageKey) =>
      _serialized(storageKey, () async {
        // A browser has no files to lock. There the tabs of the site take
        // turns through a Web Lock, which the browser drops with the tab.
        if (kIsWeb) {
          if (_heldInBrowser.contains(storageKey)) return true;
          if (!await tryBrowserLock(_browserLockName(storageKey))) {
            return false;
          }
          _heldInBrowser.add(storageKey);
          return true;
        }
        if (_held.containsKey(storageKey)) return true;
        final handle = await _lockedHandle(storageKey);
        if (handle == null) return false;
        _held[storageKey] = handle;
        return true;
      });

  /// A new handle on [storageKey]'s lock file with the lock taken, or null
  /// when another process has it. Only called from inside [_serialized].
  Future<RandomAccessFile?> _lockedHandle(String storageKey) async {
    final file = File(await _lockPathFor(storageKey));
    await file.parent.create(recursive: true);
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.exclusive);
    } on FileSystemException {
      await handle.close();
      return null;
    }
    return handle;
  }

  /// Like [tryAcquire], but throws [AccountInUseElsewhere] instead of
  /// returning false.
  Future<void> acquire(String storageKey) async {
    if (!await tryAcquire(storageKey)) {
      throw AccountInUseElsewhere(storageKey);
    }
  }

  /// Takes the lock of every account in [keys] that this process does not
  /// hold yet, and returns the ones it took, for [releaseAll] once done.
  ///
  /// All or none: when another process has one of them, the locks taken so
  /// far are given back and the result is null.
  Future<List<String>?> tryAcquireAll(Iterable<String> keys) async {
    final taken = <String>[];
    for (final key in keys) {
      if (holds(key)) continue;
      if (!await tryAcquire(key)) {
        await releaseAll(taken);
        return null;
      }
      taken.add(key);
    }
    return taken;
  }

  /// Gives back every lock in [keys].
  Future<void> releaseAll(Iterable<String> keys) async {
    for (final key in keys) {
      await release(key);
    }
  }

  /// Gives [storageKey]'s lock back. Nothing happens if it is not held.
  Future<void> release(String storageKey) => _serialized(storageKey, () async {
    if (_heldInBrowser.remove(storageKey)) {
      await releaseBrowserLock(_browserLockName(storageKey));
      return;
    }
    final handle = _held.remove(storageKey);
    if (handle == null) return;
    await _unlockAndClose(storageKey, handle);
  });

  Future<void> _unlockAndClose(
    String storageKey,
    RandomAccessFile handle,
  ) async {
    try {
      await handle.unlock();
    } catch (error) {
      // Closing releases it as well; this is only the polite way.
      debugPrint('Could not unlock account $storageKey: $error');
    }
    await handle.close();
  }

  /// Whether another window has [storageKey] open right now.
  ///
  /// False for an account this process has open: that one is open *here*.
  ///
  /// The probe uses a handle of its own and never touches [_held], so it can
  /// not give back a lock that someone in this process is relying on.
  Future<bool> isOpenElsewhere(String storageKey) =>
      _serialized(storageKey, () async {
        // In a browser this is asked every few seconds while the accounts
        // are on screen. Taking the lock to find out would, for that moment,
        // refuse it to a tab that is just starting on the account.
        if (kIsWeb) {
          if (_heldInBrowser.contains(storageKey)) return false;
          return browserLockHeld(_browserLockName(storageKey));
        }
        if (_held.containsKey(storageKey)) return false;
        final handle = await _lockedHandle(storageKey);
        if (handle == null) return true;
        await _unlockAndClose(storageKey, handle);
        return false;
      });
}

String _browserLockName(String storageKey) => 'hardline-account-$storageKey';
