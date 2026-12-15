// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  final database = ref.watch(clientProvider).database;
  if (database is HardlineStore) return _StoreValues(database);
  return MemoryAccountValues();
});
