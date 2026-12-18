// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/storage/hardline_store.dart';
import 'package:hardline/core/storage/store_cipher.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nested_transactions');
    path = '${dir.path}/store.sqlite';
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {
      // See store_cipher_test.dart.
    }
  });

  Future<HardlineStore> openAt() async => HardlineStore.init(
    name: 'test_client',
    connection: await openStore(path: path, passphrase: null),
    factory: databaseFactoryFfi,
    maxFileSize: 0,
  );

  /// What the file holds, read through a second store with empty caches.
  Future<Map<String, Object?>?> stored(String type) async {
    final reader = await openAt();
    final data = await reader.getAccountData();
    await reader.close();
    return data[type]?.content;
  }

  test('a transaction started inside another one does not undo its later '
      'writes', () async {
    // What a sync does when the push rules start fetching the own member
    // event: the fetch is not awaited, and its transaction begins while the
    // sync's is still writing.
    final store = await openAt();
    final inner = Completer<void>();

    await store.transaction(() async {
      await store.storeAccountData('a', {'n': 1});
      unawaited(
        Future(() async {
          await store.transaction(() => store.storeAccountData('b', {'n': 1}));
          inner.complete();
        }),
      );
      await inner.future;
      await store.storeAccountData('a', {'n': 2});
    });
    await store.close();

    expect(await stored('a'), {'n': 2});
    expect(await stored('b'), {'n': 1});
  });

  test('transactions one after another still each commit', () async {
    final store = await openAt();
    await store.transaction(() => store.storeAccountData('a', {'n': 1}));
    await store.transaction(() => store.storeAccountData('a', {'n': 2}));
    await store.close();

    expect(await stored('a'), {'n': 2});
  });
}
