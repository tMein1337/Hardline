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

  test('joined work that outlives the outer work still writes last', () async {
    final store = await openAt();
    final gate = Completer<void>();

    late Future<void> joined;
    await store.transaction(() async {
      await store.storeAccountData('a', {'n': 1});
      joined = store.transaction(() async {
        await gate.future;
        await store.storeAccountData('a', {'n': 2});
      });
      // The outer work ends while the joined work is still waiting.
      unawaited(Future(gate.complete));
    });
    await joined;
    await store.close();

    expect(await stored('a'), {'n': 2});
  });

  test('a transaction from a zone whose transaction has ended gets its own '
      'commit', () async {
    // The fetch outlives the sync that started it and opens its transaction
    // while the next sync is collecting writes.
    final store = await openAt();
    final gate = Completer<void>();

    late Future<void> fetch;
    await store.transaction(() async {
      fetch = Future(() async {
        await gate.future;
        await store.transaction(() => store.storeAccountData('a', {'n': 2}));
      });
    });
    await store.transaction(() async {
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // Older than what the fetch asked to store: it must not win.
      await store.storeAccountData('a', {'n': 1});
    });
    await fetch;
    await store.close();

    expect(await stored('a'), {'n': 2});
  });

  test('a transaction of another store in between does not hide the outer '
      'one', () async {
    final store = await openAt();
    final other = await HardlineStore.init(
      name: 'other_client',
      connection: await openStore(
        path: '${dir.path}/other.sqlite',
        passphrase: null,
      ),
      factory: databaseFactoryFfi,
      maxFileSize: 0,
    );

    await store
        .transaction(() async {
          await store.storeAccountData('a', {'n': 1});
          await other.transaction(() async {
            await store.transaction(
              () => store.storeAccountData('b', {'n': 1}),
            );
          });
          await store.storeAccountData('a', {'n': 2});
        })
        .timeout(const Duration(seconds: 5));
    await other.close();
    await store.close();

    expect(await stored('a'), {'n': 2});
    expect(await stored('b'), {'n': 1});
  });

  test('joined work that waits for a queued transaction does not hold the '
      'store for good', () async {
    final store = await openAt();
    final queuedOutside = Completer<Future<void>>();

    late Future<void> joined;
    await store
        .transaction(() async {
          joined = store.transaction(() async {
            // Needs a transaction from outside, which waits for this one.
            await (await queuedOutside.future);
            await store.storeAccountData('b', {'n': 1});
          });
          queuedOutside.complete(
            Zone.root.run(
              () => store.transaction(
                () => store.storeAccountData('a', {'n': 1}),
              ),
            ),
          );
        })
        .timeout(const Duration(seconds: 10));
    await joined.timeout(const Duration(seconds: 10));
    await store.close();

    expect(await stored('a'), {'n': 1});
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
