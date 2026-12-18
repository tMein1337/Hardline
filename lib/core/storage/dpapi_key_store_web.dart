// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'system_key.dart';

/// The web build's stand-in for the DPAPI store, which is Windows code over
/// FFI. Never constructed: `systemKeyStoreFor` returns null on the web.
class DpapiKeyStore implements SystemKeyStore {
  DpapiKeyStore(this.file);

  final File file;

  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String key) => throw UnsupportedError('DPAPI');

  @override
  Future<void> delete() async {}
}
