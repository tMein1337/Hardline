// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/browser.dart'
    if (dart.library.js_interop) '../platform/browser_web.dart';
import '../providers/injected_providers.dart';
import 'hardline_store.dart';

/// Values kept per account inside its database, so on-device encryption
/// covers them and signing out removes them.
abstract interface class AccountValues {
  Future<String?> read(String key);

  /// Null removes the value.
  Future<void> write(String key, String? value);
}

class _StoreValues implements AccountValues {
  _StoreValues(this._store);

  final HardlineStore _store;

  @override
  Future<String?> read(String key) => _store.readValue(key);

  @override
  Future<void> write(String key, String? value) =>
      _store.writeValue(key, value);
}

/// The web build's values: in localStorage, under a prefix for the account
/// ([browserValuesPrefix]), which removing the account deletes. Not encrypted,
/// like the rest of what a browser keeps for the app.
class _BrowserValues implements AccountValues {
  _BrowserValues(this._prefix);

  final String _prefix;

  @override
  Future<String?> read(String key) async => readBrowserValue('$_prefix$key');

  @override
  Future<void> write(String key, String? value) async =>
      writeBrowserValue('$_prefix$key', value);
}

/// What the keys of every account's values start with in the web build.
const kBrowserValuesPrefix = 'hardline.values.';

/// Where the web build keeps the values of the account whose client is
/// called [clientName].
String browserValuesPrefix(String clientName) =>
    '$kBrowserValuesPrefix$clientName.';

/// Kept in memory only, for tests and for a client without a Hardline store.
class MemoryAccountValues implements AccountValues {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

/// The active account's values.
final accountValuesProvider = Provider<AccountValues>((ref) {
  final client = ref.watch(clientProvider);
  final database = client.database;
  if (database is HardlineStore) return _StoreValues(database);
  if (kIsWeb) return _BrowserValues(browserValuesPrefix(client.clientName));
  return MemoryAccountValues();
});
