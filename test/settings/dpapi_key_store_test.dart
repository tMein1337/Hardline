// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/storage/system_key.dart';

void main() {
  test(
    'DPAPI keeps the key sealed on disk and gives it back',
    () async {
      final dir = Directory.systemTemp.createTempSync('hardline_dpapi');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = DpapiKeyStore(File('${dir.path}/device-key.dpapi'));

      expect(await store.read(), isNull);
      final key = await obtainSystemKey(store);
      expect(key, hasLength(64));
      expect(await store.read(), key);
      // Sealed, not the key itself.
      final sealed = File('${dir.path}/device-key.dpapi').readAsBytesSync();
      expect(String.fromCharCodes(sealed).contains(key!), isFalse);

      await store.delete();
      expect(await store.read(), isNull);
    },
    skip: Platform.isWindows ? false : 'DPAPI is Windows only',
  );
}
