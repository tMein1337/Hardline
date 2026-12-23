// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/accounts/account_settings_store.dart';
import 'package:hardline/features/chat/backgrounds/chat_background.dart';
import 'package:hardline/features/chat/widgets/emoji_picker.dart';
import 'package:hardline/features/search/search_prefs.dart';
import 'package:hardline/features/settings/system/system_prefs.dart';
import 'package:hardline/features/settings/transfer/settings_file.dart';
import 'package:hardline/features/settings/transfer/settings_transfer.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _me = '@me:example.org';
const _other = '@other:example.org';

Future<SharedPreferences> _prefs(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

void main() {
  final here = {
    'app_theme_v1': '{"presetId":"hardline_blue_hour"}',
    'call_hotkeys_v1': '{"version":2,"bindings":{}}',
    'emoji_skin_tone_v1': 3,
    'search_index_v1': false,
    'voice_prefs_v1:$_me': '{"volume":0.5}',
    'pinned_dms_v1:$_me': ['!dm:example.org'],
    'voice_prefs_v1:$_other': '{"volume":0.1}',
    // Stays on this computer.
    'accounts_v1': '{"entries":[{"userId":"$_me"}]}',
    'network_prefs_v1': '{"mode":"manual","proxy":"ole:secret@p:3128"}',
    'home_for_you_v1': '{"text":"a message"}',
    'window_geometry_v1': '{"x":0}',
    'kept_account_v1:$_other': 'c2VhbGVk',
    'last_homeserver': 'example.org',
  };

  test('a file carries the settings to another computer', () async {
    final text = encodeSettingsFile(
      await _prefs(here),
      appVersion: '1.0.0',
      now: DateTime.utc(2026, 12, 16),
    );
    final there = await _prefs({'app_theme_v1': '{"presetId":"dark"}'});

    final result = await applySettingsFile(there, decodeSettingsFile(text));

    expect(there.getString('app_theme_v1'), here['app_theme_v1']);
    expect(there.getString('call_hotkeys_v1'), here['call_hotkeys_v1']);
    expect(there.getInt('emoji_skin_tone_v1'), 3);
    expect(there.getBool('search_index_v1'), false);
    expect(result.changedKeys, {
      'app_theme_v1',
      'call_hotkeys_v1',
      'emoji_skin_tone_v1',
      'search_index_v1',
    });
  });

  test('nothing that stays on this computer goes into the file', () async {
    final text = encodeSettingsFile(await _prefs(here), accountUserId: _me);
    for (final key in kNotTransferred.keys) {
      expect(text, isNot(contains(key)), reason: key);
    }
    expect(text, isNot(contains('secret')));
    expect(text, isNot(contains('a message')));
    expect(text, isNot(contains('c2VhbGVk')));
    // Another account's settings are not in it either.
    expect(text, isNot(contains(_other)));
  });

  test('a setting at its default resets the other side to default', () async {
    final text = encodeSettingsFile(await _prefs({}));
    final there = await _prefs({'chat_prefs_v1': '{"x":1}'});

    await applySettingsFile(there, decodeSettingsFile(text));

    expect(there.containsKey('chat_prefs_v1'), isFalse);
  });

  test('a setting the file does not mention stays', () async {
    final file = decodeSettingsFile(
      jsonEncode({
        'format': kSettingsFileFormat,
        'version': 1,
        'settings': {'app_layout_v1': '{}'},
      }),
    );
    final there = await _prefs({'chat_prefs_v1': '{"x":1}'});

    await applySettingsFile(there, file);

    expect(there.getString('chat_prefs_v1'), '{"x":1}');
    expect(there.getString('app_layout_v1'), '{}');
  });

  group('account settings', () {
    test('are only in the file when asked for', () async {
      final prefs = await _prefs(here);
      expect(decodeSettingsFile(encodeSettingsFile(prefs)).account, isEmpty);
      final file = decodeSettingsFile(
        encodeSettingsFile(prefs, accountUserId: _me),
      );
      expect(file.accountUserId, _me);
      expect(file.account['voice_prefs_v1'], '{"volume":0.5}');
      expect(file.account['pinned_dms_v1'], ['!dm:example.org']);
    });

    test('come back for the same account', () async {
      final text = encodeSettingsFile(await _prefs(here), accountUserId: _me);
      final there = await _prefs({});

      final result = await applySettingsFile(
        there,
        decodeSettingsFile(text),
        userId: _me,
      );

      expect(result.accountApplied, isTrue);
      expect(there.getString('voice_prefs_v1:$_me'), '{"volume":0.5}');
      expect(there.getStringList('pinned_dms_v1:$_me'), ['!dm:example.org']);
    });

    test('are left out for another account', () async {
      final text = encodeSettingsFile(await _prefs(here), accountUserId: _me);
      final there = await _prefs({});

      final result = await applySettingsFile(
        there,
        decodeSettingsFile(text),
        userId: _other,
      );

      expect(result.accountApplied, isFalse);
      expect(accountSettingKeys(there, _other), isEmpty);
      expect(accountSettingKeys(there, _me), isEmpty);
      // The rest still came over.
      expect(there.getInt('emoji_skin_tone_v1'), 3);
    });
  });

  group('reading', () {
    test('refuses what is not a settings file', () {
      expect(
        () => decodeSettingsFile('not json'),
        throwsA(
          isA<SettingsFileException>().having(
            (e) => e.reason,
            'reason',
            SettingsFileProblem.notJson,
          ),
        ),
      );
      expect(
        () => decodeSettingsFile('{"name":"Midnight","colors":{}}'),
        throwsA(
          isA<SettingsFileException>().having(
            (e) => e.reason,
            'reason',
            SettingsFileProblem.notSettingsFile,
          ),
        ),
      );
    });

    test('refuses a file from a newer version', () {
      expect(
        () => decodeSettingsFile(
          jsonEncode({'format': kSettingsFileFormat, 'version': 2}),
        ),
        throwsA(
          isA<SettingsFileException>().having(
            (e) => e.reason,
            'reason',
            SettingsFileProblem.newerVersion,
          ),
        ),
      );
    });

    test('leaves out unknown keys and values of the wrong type', () {
      final file = decodeSettingsFile(
        jsonEncode({
          'format': kSettingsFileFormat,
          'version': 1,
          'settings': {
            'accounts_v1': '{}',
            'network_prefs_v1': '{}',
            'something_new_v1': '{}',
            'emoji_skin_tone_v1': 'three',
            'search_index_v1': true,
          },
          'account': {
            'userId': _me,
            'settings': {
              'pinned_dms_v1': [1, 2],
              'own_status_v1': '{}',
            },
          },
        }),
      );
      expect(file.settings, {'search_index_v1': true});
      expect(file.account, {'own_status_v1': '{}'});
    });
  });

  test('a folder that is not on this computer is dropped', () async {
    final text = encodeSettingsFile(
      await _prefs({
        'media_prefs_v1': jsonEncode({
          'filePreviews': false,
          'keepOpenedIn': r'C:\Users\Ole\Downloads',
        }),
      }),
    );
    final there = await _prefs({});

    await applySettingsFile(
      there,
      decodeSettingsFile(text),
      directoryExists: (_) => false,
    );

    expect(jsonDecode(there.getString('media_prefs_v1')!), {
      'filePreviews': false,
    });
  });

  group('a path on a server', () {
    const server = r'\\server.example\share\a.png';
    Map<String, Object?> image(String path) => {
      'kind': 'image',
      'image': path,
      'dim': 0.5,
    };
    SettingsFile file(String key, Object value) => decodeSettingsFile(
      jsonEncode({
        'format': kSettingsFileFormat,
        'version': 1,
        'settings': {key: jsonEncode(value)},
      }),
    );

    test('is told from one on this computer', () {
      for (final path in [r'C:\a.png', 'd:/a.png', '/home/me/a.png']) {
        expect(isLocalPath(path), isTrue, reason: path);
      }
      for (final path in [
        server,
        '//server.example/share/a.png',
        r'/\server.example\share\a.png',
        r'\/server.example/share/a.png',
        r'\\?\UNC\server.example\share\a.png',
        r'\\.\UNC\server.example\share\a.png',
        r'\??\UNC\server.example\share\a.png',
        r' \\server.example\share\a.png',
        'file://server.example/share/a.png',
        'a.png',
        '',
      ]) {
        expect(isLocalPath(path), isFalse, reason: path);
      }
    });

    test('does not come in as a chat background', () async {
      final prefs = await _prefs({});
      await applySettingsFile(
        prefs,
        file('chat_backgrounds_v1', {
          'global': image(server),
          'overrides': {
            '!one:x': image(server),
            '!two:x': image('/b.png'),
            '!three:x': {'kind': 'dots', 'dim': 0.1},
          },
          'images': [server, '/b.png', '//server.example/c.png'],
        }),
      );
      final stored = prefs.getString('chat_backgrounds_v1')!;
      expect(stored, isNot(contains('server.example')));
      final read = ChatBackgrounds.fromJson(jsonDecode(stored));
      expect(read.global, const ChatBackground());
      expect(read.overrides.keys, ['!two:x', '!three:x']);
      expect(read.images, ['/b.png']);
    });

    test('leaves the background there was in its place', () async {
      final prefs = await _prefs({
        'chat_backgrounds_v1': jsonEncode({
          'global': {'kind': 'dots', 'dim': 0.2},
          'overrides': {
            '!one:x': {'kind': 'ember', 'dim': 0.1},
            '!two:x': {'kind': 'ember', 'dim': 0.1},
          },
        }),
      });
      await applySettingsFile(
        prefs,
        file('chat_backgrounds_v1', {
          'global': image(server),
          'overrides': {'!one:x': image(server)},
          'images': [server],
        }),
      );
      final read = ChatBackgrounds.fromJson(
        jsonDecode(prefs.getString('chat_backgrounds_v1')!),
      );
      expect(
        read.global,
        const ChatBackground(kind: ChatBackdrop.dots, dim: 0.2),
      );
      expect(read.overrides, {
        '!one:x': const ChatBackground(kind: ChatBackdrop.ember, dim: 0.1),
      });
      expect(read.images, isEmpty);
    });

    test('stays as a background when it was chosen here before', () async {
      final backgrounds = {
        'global': image(server),
        'overrides': <String, Object?>{},
        'images': [server],
      };
      final prefs = await _prefs({
        'chat_backgrounds_v1': jsonEncode({
          'images': [server],
        }),
      });
      await applySettingsFile(prefs, file('chat_backgrounds_v1', backgrounds));
      expect(jsonDecode(prefs.getString('chat_backgrounds_v1')!), backgrounds);
    });

    test('is not even looked for as the folder of opened files', () async {
      final asked = <String>[];
      bool exists(String path) {
        asked.add(path);
        return true;
      }

      const folder = {'filePreviews': false, 'keepOpenedIn': server};
      final prefs = await _prefs({});
      await applySettingsFile(
        prefs,
        file('media_prefs_v1', folder),
        directoryExists: exists,
      );
      expect(asked, isEmpty);
      expect(jsonDecode(prefs.getString('media_prefs_v1')!), {
        'filePreviews': false,
      });

      final other = await _prefs({
        'media_prefs_v1': jsonEncode({'keepOpenedIn': '/home/me'}),
      });
      await applySettingsFile(
        other,
        file('media_prefs_v1', folder),
        directoryExists: exists,
      );
      expect(asked, isEmpty);
      expect(jsonDecode(other.getString('media_prefs_v1')!), {
        'filePreviews': false,
        'keepOpenedIn': '/home/me',
      });

      final before = await _prefs({
        'media_prefs_v1': jsonEncode({'keepOpenedIn': server}),
      });
      await applySettingsFile(
        before,
        file('media_prefs_v1', folder),
        directoryExists: exists,
      );
      expect(jsonDecode(before.getString('media_prefs_v1')!), folder);
    });
  });

  test('imported settings show without a restart', () async {
    final prefs = await _prefs({});
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    expect(container.read(skinToneProvider), 0);
    expect(container.read(searchIndexEnabledProvider), isTrue);
    expect(container.read(systemPrefsProvider).language, isNull);

    final file = decodeSettingsFile(
      jsonEncode({
        'format': kSettingsFileFormat,
        'version': 1,
        'settings': {
          'emoji_skin_tone_v1': 2,
          'search_index_v1': false,
          'system_prefs_v1': '{"language":"de"}',
        },
      }),
    );
    final result = await applySettingsFile(prefs, file);
    reloadSettings(result.changedKeys, container.invalidate);

    expect(container.read(skinToneProvider), 2);
    expect(container.read(searchIndexEnabledProvider), isFalse);
    expect(container.read(systemPrefsProvider).language, 'de');
  });

  test('every key a file can hold is reloaded after an import', () {
    expect(settingsWithReaders, {
      ...kTransferableSettings.keys,
      ...kAccountSettings.keys,
    });
    expect(kAccountSettings.keys.toSet(), kPerAccountPrefixes.toSet());
  });

  test('every preference key is either in the file or left out on purpose', () {
    // A new setting must be sorted into one of the lists in
    // settings_file.dart, or it would silently not move with the rest.
    final keyLiteral = RegExp(r"'([a-z][a-z0-9_]*_v\d+)'");
    final found = <String>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      if (file.path.contains('generated')) continue;
      if (file.path.endsWith('settings_file.dart')) continue;
      for (final match in keyLiteral.allMatches(file.readAsStringSync())) {
        found.add(match.group(1)!);
      }
    }
    final sorted = {
      ...kTransferableSettings.keys,
      ...kAccountSettings.keys,
      ...kNotTransferred.keys,
    };
    expect(found, isNotEmpty);
    expect(found.difference(sorted), isEmpty);
  });
}
