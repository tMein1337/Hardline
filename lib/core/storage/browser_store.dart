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

  // The media first: should the store fail to empty, the media is gone all
  // the same.
  @override
  Future<void> clear() async {
    await media.clear();
    await super.clear();
  }

  @override
  Future<void> clearCache() async {
    await media.clear();
    await super.clearCache();
  }

  @override
  Future<void> delete() async {
    await media.clear();
    await super.delete();
  }

  @override
  Future<void> close() async {
    media.close();
    await super.close();
  }
}
