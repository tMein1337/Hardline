// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/accounts/account_settings_store.dart';
import 'package:hardline/features/settings/sync/sync_store.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../support/fake_matrix.dart';

const _me = '@me:example.org';
const _other = '@other:example.org';

/// Keeps account data in memory, as a homeserver would.
class _Server extends FakeMatrixClient {
  final Map<String, Map<String, Object?>> data = {};

  @override
  Future<void> setAccountData(
    String userId,
    String type,
    Map<String, Object?> content,
  ) async => refuses ? throw Exception('offline') : data[type] = content;

  bool refuses = false;

  @override
  Future<Map<String, Object?>> getAccountData(
    String userId,
    String type,
  ) async {
    final found = data[type];
    if (found == null) {
      throw MatrixException.fromJson({
        'errcode': 'M_NOT_FOUND',
        'error': 'not found',
      });
    }
    return found;
  }
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'voice_prefs_v1:$_me': '{"volume":0.5}',
      'pinned_dms_v1:$_me': ['!dm:example.org'],
      'own_status_v1:$_other': '{}',
      'link_previews_v1': '{}',
    });
    prefs = await SharedPreferences.getInstance();
  });

  test('signing out without keeping deletes only that account', () async {
    await deleteAccountSettings(prefs, _me);
    expect(accountSettingKeys(prefs, _me), isEmpty);
    expect(prefs.containsKey('own_status_v1:$_other'), isTrue);
    expect(prefs.containsKey('link_previews_v1'), isTrue);
  });

  test(
    'kept settings are unreadable here and come back after sign-in',
    () async {
      final server = _Server();
      await keepAccountSettings(prefs, server, _me);

      expect(accountSettingKeys(prefs, _me), isEmpty);
      final sealed = prefs.getString('kept_account_v1:$_me')!;
      expect(sealed, isNot(contains('volume')));
      expect(sealed, isNot(contains('!dm')));
      expect(server.data[kKeptSettingsType]?['key'], isA<String>());

      expect(await restoreAccountSettings(prefs, server, _me), isTrue);
      expect(prefs.getString('voice_prefs_v1:$_me'), '{"volume":0.5}');
      expect(prefs.getStringList('pinned_dms_v1:$_me'), ['!dm:example.org']);
      expect(prefs.containsKey('kept_account_v1:$_me'), isFalse);
      expect(server.data[kKeptSettingsType], isEmpty);
    },
  );

  test('without the key on the server, the kept copy is dropped', () async {
    await keepAccountSettings(prefs, _Server(), _me);
    expect(await restoreAccountSettings(prefs, _Server(), _me), isFalse);
    expect(prefs.containsKey('kept_account_v1:$_me'), isFalse);
    expect(accountSettingKeys(prefs, _me), isEmpty);
  });

  test('leftovers name signed-out accounts, kept or plain', () async {
    await keepAccountSettings(prefs, _Server(), _me);
    final found = leftovers(prefs, {});
    expect(found.map((l) => (l.userId, l.encrypted)), [
      (_me, true),
      (_other, false),
    ]);
    expect(leftovers(prefs, {_me, _other}), isEmpty);
  });

  test(
    'settings that cannot be kept stay as they are, sync included',
    () async {
      await const StoredSync(on: true).save(prefs, _me);
      await expectLater(
        keepAccountSettings(prefs, _Server()..refuses = true, _me),
        throwsException,
      );
      expect(prefs.getString('voice_prefs_v1:$_me'), '{"volume":0.5}');
      expect(StoredSync.read(prefs, _me)?.on, isTrue);
    },
  );

  test('settings are not removed when the kept copy was not stored', () async {
    await const StoredSync(on: true).save(prefs, _me);
    SharedPreferencesStorePlatform.instance = _Full();
    await expectLater(
      keepAccountSettings(prefs, _Server(), _me),
      throwsStateError,
    );
    expect(prefs.getString('voice_prefs_v1:$_me'), '{"volume":0.5}');
    expect(StoredSync.read(prefs, _me)?.on, isTrue);
  });
}

/// A disk that takes nothing.
class _Full extends InMemorySharedPreferencesStore {
  _Full() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}
