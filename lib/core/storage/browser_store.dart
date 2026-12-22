// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

import '../matrix/media_cache.dart';
import 'nested_transactions.dart';

/// The web build's store: the SDK's own IndexedDB one, with nested
/// transactions made safe (see [JoinsNestedTransactions]), and the account's
/// [media] beside it, emptied whenever the store is.
class BrowserStore extends MatrixSdkDatabase with JoinsNestedTransactions {
  BrowserStore._(super.name, {required this.media, super.maxFileSize})
    : super.buildWithoutOpen();

  final MediaCache media;

  /// Named after `MatrixSdkDatabase.init`, which it stands in for.
  static Future<BrowserStore> init(
    String name, {
    required MediaCache media,
    int maxFileSize = 0,
  }) async {
    final store = BrowserStore._(name, media: media, maxFileSize: maxFileSize);
    await store.open();
    return store;
  }

  @override
  Future<void> clear() => _withMedia(super.clear);

  @override
  Future<void> clearCache() => _withMedia(super.clearCache);

  @override
  Future<void> delete() => _withMedia(super.delete);

  /// Empties [media] before [empty], so that it is gone should the store
  /// fail, and again after it: signing out keeps the session until the store
  /// is empty, and a picture may have been loaded meanwhile.
  Future<void> _withMedia(Future<void> Function() empty) async {
    await media.clear();
    try {
      await empty();
    } finally {
      await media.clear();
    }
  }

  @override
  Future<void> close() async {
    media.close();
    await super.close();
  }
}
