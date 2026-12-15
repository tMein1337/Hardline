// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/storage/store_cipher.dart';
import 'package:hardline/core/storage/system_key.dart';
import 'package:hardline/features/settings/store_key_boot.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory dir;
  setUp(() {
    sqfliteFfiInit();
    dir = Directory.systemTemp.createTempSync('hardline_storekey');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<String> plainStore(String name) async {
    final path = '${dir.path}/$name.sqlite';
    final db = await openStore(path: path, passphrase: null);
    await db.execute('CREATE TABLE t (k TEXT)');
    await db.insert('t', {'k': name});
    await db.close();
    return path;
  }

  test('a new key is 256 random bits in hex', () {
    final a = newSystemKey();
    expect(a, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(newSystemKey(), isNot(a));
  });

  test('plain stores move to the system key, data and all', () async {
    final key = newSystemKey();
    final a = await plainStore('a');
    final b = await plainStore('b');
    final missing = '${dir.path}/not-yet.sqlite';

    expect(await encryptPlainStores([a, b, missing], key), isTrue);

    for (final path in [a, b]) {
      expect(await storeIsEncrypted(path), isTrue);
      expect(await storeOpensWith(path, key), isTrue);
      final db = await openStore(path: path, passphrase: key);
      expect(await db.query('t'), hasLength(1));
      await db.close();
    }
    expect(File(missing).existsSync(), isFalse);
    expect(await storeOpensWith(a, newSystemKey()), isFalse);
  });

  test('a key that cannot be kept is never used', () async {
    expect(await obtainSystemKey(_BrokenKeyStore()), isNull);
  });

  test('an existing key is reused', () async {
    final store = _MemoryKeyStore();
    final first = await obtainSystemKey(store);
    expect(first, isNotNull);
    expect(await obtainSystemKey(store), first);
  });
}

class _MemoryKeyStore implements SystemKeyStore {
  String? _key;

  @override
  Future<String?> read() async => _key;

  @override
  Future<void> write(String key) async => _key = key;

  @override
  Future<void> delete() async => _key = null;
}

/// Accepts the write but loses it, like a keyring that is not really there.
class _BrokenKeyStore implements SystemKeyStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String key) async {}

  @override
  Future<void> delete() async {}
}
