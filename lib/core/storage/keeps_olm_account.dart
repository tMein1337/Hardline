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
  ) async {
    var account = olmAccount;
    if (account == null) {
      final stored = await super.getClient(name);
      if (stored?['user_id'] == userId && stored?['device_id'] == deviceId) {
        account = stored?['olm_account'] as String?;
      }
    }
    await super.updateClient(
      homeserverUrl,
      token,
      tokenExpiresAt,
      refreshToken,
      userId,
      deviceId,
      deviceName,
      prevBatch,
      account,
      oidcClientId,
    );
  }
}
