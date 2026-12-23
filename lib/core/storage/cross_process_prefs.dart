// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences_linux/shared_preferences_linux.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';

import 'counting_prefs.dart';

/// Lets two Hardline processes write the one preferences file without undoing
/// each other's changes.
///
/// On Windows and Linux, `shared_preferences` keeps every setting in a single
/// JSON file, reads it once, and from then on writes its own in-memory copy
/// back whole on every change. With one process that is fine. With two — a
/// second window opened with "Open in new window" — each would write its
/// stale copy over the other's changes, the account list included.
///
/// So every operation here takes a fresh instance of the platform's own store,
/// which has nothing cached and therefore reads the file first, changes the one
/// key it is asked to, and writes the result: a read-modify-write per key.
/// Using the platform's own class keeps the file and its format exactly where
/// they were, so nothing is migrated and nothing is lost by updating.
///
/// The read and the write are two steps, so they run under a lock: a file lock
/// between processes, and a queue inside this one — the file lock alone does
/// not separate two writes from the same process on macOS and Linux, where
/// such locks belong to the process.
///
/// `SharedPreferences` keeps its own cache above this store, so reads are still
/// served from memory. A change made in another window shows up here after
/// `SharedPreferences.reload()` or the next launch; the account list reloads
/// before every change (see `account_registry.dart`).
///
/// macOS needs none of this: `NSUserDefaults` already writes single keys and
/// is shared between processes by the system.
class CrossProcessPrefsStore extends SharedPreferencesStorePlatform {
  CrossProcessPrefsStore({required this.fresh, required this.lockPath});

  /// A new instance of the platform's store, with nothing cached.
  final SharedPreferencesStorePlatform Function() fresh;

  /// The file the processes lock while one of them changes the preferences.
  final Future<String> Function() lockPath;

  /// Shared by every instance: there is one per process in the app, but the
  /// file lock cannot be what separates two in one process (see above).
  static Future<void> _queue = Future.value();

  /// Runs [op] on a fresh store, alone in this process and among processes.
  Future<T> _locked<T>(
    Future<T> Function(SharedPreferencesStorePlatform store) op,
  ) {
    final run = _queue.then((_) async {
      final lockFile = File(await lockPath());
      await lockFile.parent.create(recursive: true);
      final handle = await lockFile.open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.blockingExclusive);
        return await op(fresh());
      } finally {
        // Closing releases the lock too; unlocking first is only tidy.
        try {
          await handle.unlock();
        } catch (_) {}
        await handle.close();
      }
    });
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _locked((store) => store.setValue(valueType, key, value));

  @override
  Future<bool> remove(String key) => _locked((store) => store.remove(key));

  @override
  Future<bool> clear() => _locked((store) => store.clear());

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) =>
      _locked((store) => store.clearWithParameters(parameters));

  @override
  // ignore: deprecated_member_use
  Future<bool> clearWithPrefix(String prefix) =>
      // ignore: deprecated_member_use
      _locked((store) => store.clearWithPrefix(prefix));

  @override
  // ignore: deprecated_member_use
  Future<Map<String, Object>> getAllWithPrefix(String prefix) =>
      // ignore: deprecated_member_use
      _locked((store) => store.getAllWithPrefix(prefix));

  @override
  Future<Map<String, Object>> getAll() => _locked((store) => store.getAll());

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) => _locked((store) => store.getAllWithParameters(parameters));
}

/// Puts [CrossProcessPrefsStore] under `SharedPreferences` where the platform
/// needs it, and [CountingPrefsStore] everywhere. Must run before the first
/// `SharedPreferences.getInstance()`.
void installCrossProcessPrefs() {
  // Only in place of the platform's own store. A test that has put an
  // in-memory store there with `setMockInitialValues` keeps it: replacing it
  // would point the test at the real preferences file.
  final current = SharedPreferencesStorePlatform.instance;
  if (current is InMemorySharedPreferencesStore) return;
  SharedPreferencesStorePlatform.instance = CountingPrefsStore(
    kIsWeb ? current : _crossProcess(current),
  );
}

SharedPreferencesStorePlatform _crossProcess(
  SharedPreferencesStorePlatform current,
) {
  final SharedPreferencesStorePlatform Function() fresh;
  if (current is SharedPreferencesWindows) {
    fresh = SharedPreferencesWindows.new;
  } else if (current is SharedPreferencesLinux) {
    fresh = SharedPreferencesLinux.new;
  } else {
    return current;
  }
  return CrossProcessPrefsStore(
    fresh: fresh,
    lockPath: () async => p.join(
      (await getApplicationSupportDirectory()).path,
      'shared_preferences.lock',
    ),
  );
}
