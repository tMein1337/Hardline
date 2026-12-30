// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

/// Keeps the encryption account of a device through a start without the
/// encryption library.
///
/// The SDK then writes the session back without one, which deletes the
/// device's keys. The next start would publish new ones for the same device,
/// and nobody could write to it any more.
mixin KeepsOlmAccount on MatrixSdkDatabase {
  /// Read in the transaction that writes it back: a new one may be stored at
  /// any time.
  Future<String?> _keptAccount(String userId, String? deviceId) async {
    final stored = await super.getClient(name);
    return stored?['user_id'] == userId && stored?['device_id'] == deviceId
        ? stored!['olm_account'] as String?
        : null;
  }

  /// What the SDK calls on every start, not only after a sign-in.
  @override
  Future<int> insertClient(
    String name,
    String homeserverUrl,
    String token,
    DateTime? tokenExpiresAt,
    String? refreshToken,
    String userId,
    String? deviceId,
    String? deviceName,
    String? prevBatch,
    String? olmAccount,
    String? oidcClientId,
  ) async {
    late int id;
    await transaction(() async {
      id = await super.insertClient(
        name,
        homeserverUrl,
        token,
        tokenExpiresAt,
        refreshToken,
        userId,
        deviceId,
        deviceName,
        prevBatch,
        olmAccount ?? await _keptAccount(userId, deviceId),
        oidcClientId,
      );
    });
    return id;
  }

  @override
  Future<void> updateClient(
    String homeserverUrl,
    String token,
    DateTime? tokenExpiresAt,
    String? refreshToken,
    String userId,
    String? deviceId,
    String? deviceName,
    String? prevBatch,
    String? olmAccount,
    String? oidcClientId,
  ) => transaction(
    () async => super.updateClient(
      homeserverUrl,
      token,
      tokenExpiresAt,
      refreshToken,
      userId,
      deviceId,
      deviceName,
      prevBatch,
      olmAccount ?? await _keptAccount(userId, deviceId),
      oidcClientId,
    ),
  );
}
