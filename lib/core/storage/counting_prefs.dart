// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// Counts the writes that go to [inner].
///
/// `SharedPreferences.reload()` puts what it read in the place of its whole
/// cache. Something stored while it was reading is on the disk, but no longer
/// in memory until the next one. Whoever reloads while the app is in use can
/// tell by [writes], and reads once more.
class CountingPrefsStore extends SharedPreferencesStorePlatform {
  CountingPrefsStore(this.inner);

  final SharedPreferencesStorePlatform inner;

  static int writes = 0;

  Future<bool> _counted(Future<bool> Function() write) {
    writes++;
    return write();
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _counted(() => inner.setValue(valueType, key, value));

  @override
  Future<bool> remove(String key) => _counted(() => inner.remove(key));

  @override
  Future<bool> clear() => _counted(inner.clear);

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) =>
      _counted(() => inner.clearWithParameters(parameters));

  @override
  // ignore: deprecated_member_use
  Future<bool> clearWithPrefix(String prefix) =>
      // ignore: deprecated_member_use
      _counted(() => inner.clearWithPrefix(prefix));

  @override
  // ignore: deprecated_member_use
  Future<Map<String, Object>> getAllWithPrefix(String prefix) =>
      // ignore: deprecated_member_use
      inner.getAllWithPrefix(prefix);

  @override
  Future<Map<String, Object>> getAll() => inner.getAll();

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) => inner.getAllWithParameters(parameters);
}
