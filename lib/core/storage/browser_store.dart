// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

import 'nested_transactions.dart';

/// The web build's store: the SDK's own IndexedDB one, with nested
/// transactions made safe (see [JoinsNestedTransactions]).
class BrowserStore extends MatrixSdkDatabase with JoinsNestedTransactions {
  BrowserStore._(super.name, {super.maxFileSize}) : super.buildWithoutOpen();

  /// Named after `MatrixSdkDatabase.init`, which it stands in for.
  static Future<BrowserStore> init(String name, {int maxFileSize = 0}) async {
    final store = BrowserStore._(name, maxFileSize: maxFileSize);
    await store.open();
    return store;
  }
}
