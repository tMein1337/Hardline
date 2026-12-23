// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// All of Hardline's settings as one file, to carry them to another computer
/// (Windows to NixOS, a reinstall) or keep a copy.
///
/// The file holds the preference values exactly as the store keeps them, so
/// every controller reads an imported value the way it reads its own: a value
/// it cannot make sense of falls back to its default, as it always has.
///
/// Nothing that signs anybody in goes into it. Tokens, keys and the account
/// list are not in the preference store at all (they live in the encrypted
/// database and the system's secret store); the preference keys that come
/// close are listed in [kNotTransferred] and left out on purpose.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../accounts/account_settings_store.dart';

/// Written into every file, so that some other JSON is never read as one.
const kSettingsFileFormat = 'hardline-settings';

/// The file's own version. A newer file is refused rather than half read.
const kSettingsFileVersion = 1;

const kSettingsFileExtension = '.hardline-settings.json';

/// How a preference is stored.
enum PrefType { string, boolean, integer, stringList }

/// The settings that belong to this program on any computer, by preference
/// key. Each is read and written by exactly one controller.
const kTransferableSettings = <String, PrefType>{
  // Appearance
  'app_theme_v1': PrefType.string,
  'theme_library_v1': PrefType.string,
  'app_layout_v1': PrefType.string,
  'shell_prefs_v1': PrefType.string,
  'home_cards_v1': PrefType.string,
  'space_cards_v1': PrefType.string,
  'chat_backgrounds_v1': PrefType.string,
  // Chat
  'chat_prefs_v1': PrefType.string,
  'media_prefs_v1': PrefType.string,
  'link_previews_v1': PrefType.string,
  'preview_templates_v1': PrefType.string,
  'emoji_skin_tone_v1': PrefType.integer,
  'search_index_v1': PrefType.boolean,
  'room_directory_v1': PrefType.string,
  'quiet_hours_v1': PrefType.string,
  // Calls, overlay, hotkeys
  'call_view_v1': PrefType.string,
  'overlay_prefs_v1': PrefType.string,
  'call_hotkeys_v1': PrefType.string,
  'app_hotkeys_v1': PrefType.string,
  'share_hotkey_target_v1': PrefType.string,
  // Everything else
  'system_prefs_v1': PrefType.string,
  'security_prefs_v1': PrefType.string,
  'sas_display_v1': PrefType.string,
  'update_prefs_v1': PrefType.string,
};

/// One account's own settings, as `<prefix>:<user id>` in the store. They
/// hold opinions about other people (volumes, who is followed, pinned chats),
/// so they only go into a file when asked for, and only come back for the
/// same account.
const kAccountSettings = <String, PrefType>{
  'activity_prefs_v1': PrefType.string,
  'own_status_v1': PrefType.string,
  'pinned_dms_v1': PrefType.stringList,
  'pinned_dms_top_v1': PrefType.stringList,
  'quiet_hours_claim_v1': PrefType.string,
  'voice_prefs_v1': PrefType.string,
};

/// Preference keys that stay on this computer, and why. Every key in the
/// store is either here or above; a test holds the code to that.
const kNotTransferred = <String, String>{
  'accounts_v1': 'which accounts are signed in here',
  'chat_window_frames_v1': "this computer's screens, kept with the account",
  'chat_windows_open_v1':
      'room ids of the chats open in windows, kept with the account',
  'kept_account_v1': 'settings of signed-out accounts, encrypted',
  'home_for_you_v1': 'message text from your rooms',
  'network_prefs_v1': "this computer's network; may hold a proxy password",
  'window_geometry_v1': "this computer's screens",
  'first_start_tour_v1': 'whether the tour has run on this computer',
  'last_homeserver': 'the last address typed on the sign-in screen',
};

/// A file that is not a settings file, or not one this version can read.
class SettingsFileException implements Exception {
  const SettingsFileException(this.reason);

  final SettingsFileProblem reason;

  @override
  String toString() => 'SettingsFileException($reason)';
}

enum SettingsFileProblem { notJson, notSettingsFile, newerVersion }

/// What a settings file holds, checked.
@immutable
class SettingsFile {
  const SettingsFile({
    required this.settings,
    this.accountUserId,
    this.account = const {},
    this.exported,
    this.appVersion,
  });

  /// By preference key. Null means the setting was at its default.
  final Map<String, Object?> settings;

  /// Whose [account] settings these are, if the file has any.
  final String? accountUserId;

  /// By prefix from [kAccountSettings].
  final Map<String, Object?> account;

  final DateTime? exported;
  final String? appVersion;

  int get length => settings.length + account.length;
}

/// The file for what [prefs] holds now. With [accountUserId], that account's
/// own settings come along.
String encodeSettingsFile(
  SharedPreferences prefs, {
  String? accountUserId,
  String? appVersion,
  DateTime? now,
}) {
  final json = <String, Object?>{
    'format': kSettingsFileFormat,
    'version': kSettingsFileVersion,
    'exported': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'app': ?appVersion,
    // Every key, also those at their default, so that importing makes the
    // other computer match rather than only adding what was changed here.
    'settings': {
      for (final key in kTransferableSettings.keys) key: prefs.get(key),
    },
    if (accountUserId != null)
      'account': {
        'userId': accountUserId,
        'settings': {
          for (final prefix in kAccountSettings.keys)
            prefix: prefs.get('$prefix:$accountUserId'),
        },
      },
  };
  return '${const JsonEncoder.withIndent('  ').convert(json)}\n';
}

/// Reads [text]. Keys this version does not know and values of the wrong
/// type are left out, not refused: a file from a newer build of the same
/// version still brings over everything this build understands.
SettingsFile decodeSettingsFile(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw const SettingsFileException(SettingsFileProblem.notJson);
  }
  if (json is! Map || json['format'] != kSettingsFileFormat) {
    throw const SettingsFileException(SettingsFileProblem.notSettingsFile);
  }
  final version = json['version'];
  if (version is! int) {
    throw const SettingsFileException(SettingsFileProblem.notSettingsFile);
  }
  if (version > kSettingsFileVersion) {
    throw const SettingsFileException(SettingsFileProblem.newerVersion);
  }

  final account = json['account'];
  final userId = account is Map ? account['userId'] : null;
  final accountSettings = account is Map ? account['settings'] : null;
  final exported = json['exported'];
  final app = json['app'];
  return SettingsFile(
    settings: _checked(json['settings'], kTransferableSettings),
    accountUserId: userId is String && userId.isNotEmpty ? userId : null,
    account: userId is String && userId.isNotEmpty
        ? _checked(accountSettings, kAccountSettings)
        : const {},
    exported: exported is String ? DateTime.tryParse(exported) : null,
    appVersion: app is String ? app : null,
  );
}

Map<String, Object?> _checked(Object? raw, Map<String, PrefType> known) => {
  if (raw is Map)
    for (final MapEntry(:key, :value) in raw.entries)
      if (known[key] case final type?)
        if (value == null || _fits(value, type)) key as String: value,
};

bool _fits(Object value, PrefType type) => switch (type) {
  PrefType.string => value is String,
  PrefType.boolean => value is bool,
  PrefType.integer => value is int,
  PrefType.stringList => value is List && value.every((v) => v is String),
};

/// Reads what is stored now, with what another Hardline window has changed
/// since this one last did. Gives the keys that hold something else than
/// before: the controllers that read those are out of date.
Future<Set<String>> reloadPrefs(SharedPreferences prefs) async {
  final known = {for (final key in prefs.getKeys()) key: prefs.get(key)};
  await prefs.reload();
  return {
    for (final key in {...known.keys, ...prefs.getKeys()})
      if (!_same(known[key], prefs.get(key))) key,
  };
}

/// What [applySettingsFile] did.
@immutable
class SettingsImportResult {
  const SettingsImportResult({
    required this.changedKeys,
    required this.accountApplied,
  });

  /// Preference keys that now hold something else than this window knew,
  /// whether from the file or from another Hardline window.
  final Set<String> changedKeys;

  /// False when the file had account settings for another account (or this
  /// window has none signed in) and they were left out.
  final bool accountApplied;
}

/// Writes [file] into [prefs]. Settings the file does not mention stay as
/// they are; ones it holds as null go back to their default.
///
/// The account part is only taken when [userId] is the account it was
/// exported from: volumes and pinned chats of one account mean nothing, or
/// something unwanted, for another.
///
/// [directoryExists] is asked about folders named in a setting; one that is
/// not on this computer (a Windows path on NixOS) is dropped, so the setting
/// falls back to its default instead of pointing nowhere.
Future<SettingsImportResult> applySettingsFile(
  SharedPreferences prefs,
  SettingsFile file, {
  String? userId,
  bool Function(String path)? directoryExists,
}) async {
  final exists = directoryExists ?? (path) => Directory(path).existsSync();

  // It writes what differs, so it has to compare with what is stored now.
  // What another window has changed is new to this one too.
  final changed = await reloadPrefs(prefs);

  Future<void> write(String key, Object? value) async {
    final before = prefs.get(key);
    if (_same(before, value)) return;
    switch (value) {
      case null:
        await prefs.remove(key);
      case final String s:
        await prefs.setString(key, s);
      case final bool b:
        await prefs.setBool(key, b);
      case final int i:
        await prefs.setInt(key, i);
      case final List<Object?> list:
        await prefs.setStringList(key, list.cast<String>());
    }
    changed.add(key);
  }

  for (final MapEntry(:key, :value) in file.settings.entries) {
    await write(key, _localised(key, value, exists));
  }

  final accountApplied =
      file.accountUserId != null && file.accountUserId == userId;
  if (accountApplied) {
    for (final MapEntry(key: prefix, :value) in file.account.entries) {
      if (!kPerAccountPrefixes.contains(prefix)) continue;
      await write('$prefix:$userId', value);
    }
  }
  return SettingsImportResult(
    changedKeys: changed,
    accountApplied: accountApplied || file.account.isEmpty,
  );
}

/// [value] with what only makes sense on the computer it came from taken out.
Object? _localised(String key, Object? value, bool Function(String) exists) {
  if (key != 'media_prefs_v1' || value is! String) return value;
  try {
    final json = jsonDecode(value);
    if (json is! Map) return value;
    final folder = json['keepOpenedIn'];
    if (folder is! String || folder.isEmpty || exists(folder)) return value;
    return jsonEncode({...json}..remove('keepOpenedIn'));
  } on FormatException {
    return value;
  }
}

bool _same(Object? a, Object? b) =>
    a is List && b is List ? listEquals(a, b) : a == b;
