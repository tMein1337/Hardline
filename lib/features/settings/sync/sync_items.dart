// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Which settings follow the account to its other computers, cut into the
/// single items that are compared one by one.
///
/// Most preferences are one JSON object with many settings in it. Those are
/// compared by field, so that changing the clock on one computer and the
/// drafts on another keeps both, and so that a field that belongs to the
/// computer (a microphone, a card's width) can stay out.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/app_theme_state.dart';
import '../../../theme/palettes.dart';
import '../../../theme/theme_entry.dart';
import '../../activity/activity_prefs_state.dart';
import '../../chat/attachments/media_prefs.dart';
import '../../chat/backgrounds/chat_background.dart';
import '../../chat/chat_prefs.dart';
import '../../chat/link_previews/builtin_templates.dart';
import '../../chat/link_previews/link_preview_prefs.dart';
import '../../chat/link_previews/preview_template_prefs.dart';
import '../../chat/link_previews/site_groups.dart';
import '../../shell/floating/shell_prefs.dart';
import '../../voice/call_view_prefs.dart';
import '../../voice/voice_prefs_state.dart';
import '../security_prefs.dart';
import '../system/system_prefs.dart';
import '../transfer/settings_file.dart';

/// What can be switched on and off under "What to sync". Each travels as its
/// own piece of account data, which also keeps the pieces small.
enum SyncGroup {
  appearance,
  chat,

  /// Apart from the rest: what others learn about you and what is shown
  /// openly may differ at work and at home.
  privacy,
  calls,

  /// Off until asked for: keyboards differ.
  hotkeys(onByDefault: false),
  people;

  const SyncGroup({this.onByDefault = true});

  static final Set<SyncGroup> defaults = {
    for (final group in values)
      if (group.onByDefault) group,
  };

  final bool onByDefault;

  /// The account data type the group is stored under. The name is part of
  /// the encryption, so one group cannot be passed off as another.
  String get type => 'org.hardline.settings_sync.$name';
}

/// Preferences compared as a whole.
const _whole = <SyncGroup, List<String>>{
  SyncGroup.appearance: ['app_layout_v1', 'home_cards_v1', 'space_cards_v1'],
  SyncGroup.chat: ['emoji_skin_tone_v1', 'quiet_hours_v1', 'sas_display_v1'],
  SyncGroup.hotkeys: [
    'call_hotkeys_v1',
    'app_hotkeys_v1',
    'share_hotkey_target_v1',
  ],
  SyncGroup.people: ['space_order_v1'],
};

/// The fields of preferences compared one by one.
const _fields = <SyncGroup, Map<String, List<String>>>{
  SyncGroup.appearance: {
    'shell_prefs_v1': [
      'dockAutoHide',
      'dockAutoHideWide',
      'dragFillEdge',
      'showLiveNow',
      'showForYou',
      'showSecondSideCard',
      'portraitBelow',
      'ultrawideAbove',
      'maxChatWidth',
    ],
    'app_theme_v1': ['presetId', 'overrides', 'tooltipDelayMs'],
    'theme_library_v1': ['entries'],
    'chat_backgrounds_v1': ['global', 'overrides'],
    'system_prefs_v1': ['language'],
  },
  SyncGroup.chat: {
    'chat_prefs_v1': [
      'keepDrafts',
      'notify',
      'showDeleted',
      'showJoinLeave',
      'showProfileChanges',
      'showHiddenEvents',
      'use24HourClock',
      'ctrlEnterSends',
      'showFormattingBar',
      'spellCheck',
      'spellCheckLanguage',
      'showReadReceipts',
      'pinnedBanner',
    ],
    'media_prefs_v1': ['filePreviews', 'autoLoadMb'],
    'room_directory_v1': ['servers'],
    'preview_templates_v1': ['order', 'disabled', 'imported'],
  },
  SyncGroup.privacy: {
    'chat_prefs_v1': [
      'notificationPreview',
      'sendTyping',
      'publicReceipts',
      'sharePresence',
    ],
    'link_previews_v1': [
      'normal',
      'encrypted',
      'fallback',
      'allowUnlisted',
      'groups',
      'mySites',
      'builtInGroups',
      'groupOrder',
    ],
    'security_prefs_v1': ['confirmLinks', 'trustedSites'],
  },
  SyncGroup.calls: {
    'call_view_v1': [
      'layout',
      'hideBars',
      'alwaysShowTop',
      'alwaysShowControls',
      'pinButtons',
      'pip',
      'doubleClickMs',
      'receiveLimit',
      'receiveFps',
      'showCameras',
      'showScreens',
      'hiddenDisplay',
      'sendScreenLayers',
      'screenShareFps',
    ],
    'voice_prefs_v1': [
      'askAudioWhenSharing',
      'micBitrateKbps',
      'echoCancellation',
      'noiseSuppression',
      'strongNoiseSuppression',
      'autoGainControl',
      'highPassFilter',
      'doubleClickToJoin',
      'callSounds',
      'participantSounds',
      'controlSounds',
    ],
  },
  SyncGroup.hotkeys: {
    'voice_prefs_v1': ['pushToTalk', 'pushToTalkKey', 'pushToTalkReleaseMs'],
  },
  SyncGroup.people: {
    'pinned_dms_v1': ['entries', 'order'],
    'pinned_dms_top_v1': ['entries', 'order'],
    'dock_chats_v1': ['entries', 'order'],
    'activity_prefs_v1': [
      'following',
      'recentWindowMs',
      'showVoice',
      'showActive',
      'showMessages',
      'backfillOnLaunch',
    ],
    'voice_prefs_v1': ['users'],
  },
};

/// Fields that are a map with one entry per person, site or room, each of
/// which is a setting of its own.
const _maps = {
  'chat_backgrounds_v1/overrides',
  'security_prefs_v1/trustedSites',
  'voice_prefs_v1/users',
  _builtInGroups,
  _mySites,
  ..._creations,
  ..._sets,
};

/// Lists of things somebody made or imported, each with an `id`, synced one
/// by one like the entries of a map. Joining in adds them to those of the
/// other computers instead of replacing them: a theme is work, and one more
/// in the list is in nobody's way.
const _creations = {
  'theme_library_v1/entries',
  'link_previews_v1/groups',
  'preview_templates_v1/imported',
};

/// Lists of ids, synced one by one: what is pinned on one computer while the
/// other is offline must not go missing.
const _sets = {
  'pinned_dms_v1/entries',
  'pinned_dms_top_v1/entries',
  'dock_chats_v1/entries',
  'activity_prefs_v1/following',
  'room_directory_v1/servers',
  _disabledTemplates,
};

/// Which of the site groups every version brings are switched on. One that
/// is missing here is from a newer Hardline, not removed.
const _builtInGroups = 'link_previews_v1/builtInGroups';

/// Which preview templates are switched off, one by one: a template that
/// comes along when a computer joins in stays off.
const _disabledTemplates = 'preview_templates_v1/disabled';

/// The sites somebody allowed or blocked themselves, one by one: a site
/// blocked on one computer must not be forgotten for one allowed on another.
const _mySites = 'link_previews_v1/mySites';

/// The link preview settings with their site groups taken apart: those
/// somebody added, what is in the one they add single sites to, the switches
/// of the built-in ones, and the order of all.
Map<String, Object?> _splitGroups(Map<String, Object?> json) {
  final groups = json['groups'];
  if (groups is! List) return json;
  final all = groups.whereType<Map<String, Object?>>().where(
    (g) => g['id'] is String,
  );
  final builtIn = {
    for (final g in builtInSiteGroups) g.id: g.enabled,
    for (final g in all)
      if (g['builtIn'] == true) g['id']! as String: g['enabled'] != false,
  };
  List<Object?> sites(String list) => [
    for (final g in all)
      if (g['id'] == kMySitesId)
        if (g[list] case final List<Object?> sites) ...sites,
  ];
  return {
    ...json,
    'groups': [
      for (final g in all)
        if (g['id'] == kMySitesId)
          {...g}
            ..remove('allow')
            ..remove('block')
        else if (g['builtIn'] != true)
          g,
    ],
    'mySites': {
      for (final site in sites('allow')) '$site': 'allow',
      for (final site in sites('block')) '$site': 'block',
    },
    'builtInGroups': builtIn,
    'groupOrder': _order({for (final g in all) g['id'], ...builtIn.keys}),
  };
}

/// [ids] without the end that is as [_joinGroups] puts it anyway. A group
/// that an update brings goes last, which must not look like somebody had
/// sorted them.
List<Object?> _order(Set<Object?> ids) {
  final order = ids.toList();
  final builtIn = [for (final g in builtInSiteGroups) g.id];
  var length = order.length;
  while (length > 0) {
    final kept = order.take(length - 1).toSet();
    final rest = builtIn.where((id) => !kept.contains(id));
    if (!listEquals(order.sublist(length - 1), rest.toList())) break;
    length--;
  }
  return order.sublist(0, length);
}

/// Whether [value] is that of a built-in site group nobody has switched yet:
/// an update brought it, and what another computer has for it counts.
bool cameWithUpdate(String id, Object? value) => builtInSiteGroups.any(
  (g) => id == '$_builtInGroups/${g.id}' && value == g.enabled,
);

/// Puts together what [_splitGroups] took apart. A group the order lacks was
/// added elsewhere at the same time and goes first, as it does when added.
Map<String, Object?> _joinGroups(Map<String, Object?> split) {
  final json = {...split};
  final groups = json.remove('builtInGroups');
  final order = json.remove('groupOrder');
  final sites = _entries(json.remove('mySites'));
  final all = {
    if (sites.isNotEmpty)
      kMySitesId: {'id': kMySitesId, 'name': l10n.mySites, 'enabled': true},
    for (final g in json['groups'] as List<Object?>? ?? const [])
      if (g case {'id': final String id}) id: g,
    if (groups is Map)
      for (final MapEntry(:key, :value) in groups.entries)
        key: {'id': key, 'enabled': value != false, 'builtIn': true},
  };
  if (all[kMySitesId] case final mine?) {
    all[kMySitesId] = {
      ...mine,
      for (final list in ['allow', 'block'])
        list: [
          for (final MapEntry(:key, :value) in sites.entries)
            if (value == list) key,
        ],
    };
  }
  final ordered = {
    if (order is List)
      for (final id in order) id: ?all.remove(id),
  };
  return {
    ...json,
    'groups': [
      for (final g in all.values)
        if (g['builtIn'] != true) g,
      ...ordered.values,
      for (final g in all.values)
        if (g['builtIn'] == true) g,
    ],
  };
}

/// Preferences stored as a plain list of ids. Here they are read as an
/// object, with the ids as `entries` and their `order` apart from them.
const _idLists = {'pinned_dms_v1', 'pinned_dms_top_v1', 'dock_chats_v1'};

/// Preferences and fields that stay on the computer although a settings file
/// can carry them, and why. A test holds every setting to being either here
/// or above.
const kNotSynced = <String, String>{
  'search_index_v1': 'whether messages are indexed on this computer',
  'overlay_prefs_v1': "this computer's screens and games",
  'update_prefs_v1': 'how this installation updates',
  'own_status_v1': 'your status reaches the homeserver by itself',
  'quiet_hours_claim_v1': 'what quiet hours switched on this computer',
  'shell_prefs_v1/fillHeight': 'card sizes depend on the window',
  'shell_prefs_v1/roomCardWidth': 'card sizes depend on the window',
  'shell_prefs_v1/sideCardWidth': 'card sizes depend on the window',
  'shell_prefs_v1/splitFraction': 'card sizes depend on the window',
  'shell_prefs_v1/sideSplit': 'card sizes depend on the window',
  'shell_prefs_v1/phoneBlur': 'how fast this phone is',
  'shell_prefs_v1/sideCardOpen': 'what is open right now',
  'shell_prefs_v1/sideCardOpenWide': 'what is open right now',
  'shell_prefs_v1/sideTab': 'what is open right now',
  'shell_prefs_v1/secondTab': 'what is open right now',
  'chat_backgrounds_v1/images': 'files on this computer',
  'system_prefs_v1/closeToTray': 'how the app sits on this computer',
  'system_prefs_v1/startMinimized': 'how the app sits on this computer',
  'system_prefs_v1/rememberWindow': 'how the app sits on this computer',
  'system_prefs_v1/reopenChatWindows': 'how the app sits on this computer',
  'media_prefs_v1/keepOpenedIn': 'a folder on this computer',
  'app_theme_v1/textScale': "this computer's screen",
  'link_previews_v1/hidden': 'single messages, and up to thousands of them',
  'theme_library_v1/version': 'not a setting',
  'activity_prefs_v1/version': 'not a setting',
  'voice_prefs_v1/version': 'not a setting',
  'voice_prefs_v1/meterScale': 'not a setting',
  'voice_prefs_v1/selfMuted': 'what is on right now',
  'voice_prefs_v1/deafened': 'what is on right now',
  'voice_prefs_v1/shareSystemAudio': "this computer's sound",
  'voice_prefs_v1/shareAllProgramsAudio': "this computer's sound",
  'voice_prefs_v1/verboseCallLog': 'for finding a fault on this computer',
  'voice_prefs_v1/micThresholdDb': "this computer's microphone",
  'voice_prefs_v1/micGainDb': "this computer's microphone",
  'voice_prefs_v1/noiseGate': "this computer's microphone",
  'voice_prefs_v1/inputDevice': "this computer's microphone",
  'voice_prefs_v1/outputDevice': "this computer's speakers",
  'voice_prefs_v1/appVolume': "this computer's speakers",
};

/// What each preference holds before anything in it was changed. A
/// preference is written whole on its first change, so without these every
/// other field in it would look changed too.
final Map<String, Map<String, Object?>> kSyncDefaults = {
  'shell_prefs_v1': const ShellPrefs().toJson(),
  'app_theme_v1': const AppThemeState().toJson(),
  for (final key in _idLists)
    key: const {'entries': <String>[], 'order': <String>[]},
  'theme_library_v1': const ThemeLibraryState().toJson(),
  'preview_templates_v1': const {
    'order': <Object?>[],
    'disabled': <Object?>[],
    'imported': <Object?>[],
  },
  'chat_backgrounds_v1': const ChatBackgrounds().toJson(),
  'system_prefs_v1': {...const SystemPrefs().toJson(), 'language': null},
  'chat_prefs_v1': const ChatPrefsState().toJson(),
  'media_prefs_v1': const MediaPrefs().toJson(),
  'room_directory_v1': const {'servers': <String>[]},
  'link_previews_v1': _splitGroups(const LinkPreviewPrefs().toJson()),
  'security_prefs_v1': {
    ...const SecurityPrefsState().toJson(),
    'trustedSites': const <String, Object?>{},
  },
  'call_view_v1': const CallViewPrefs().toJson(),
  'voice_prefs_v1': const VoicePrefsState.empty().toJson(),
  'activity_prefs_v1': const ActivityPrefsState.empty().toJson(),
};

/// What this version makes of a preference: read and written again.
final Map<String, Map<String, Object?> Function(Map<String, Object?> json)>
_rewritten = {
  'shell_prefs_v1': (json) => ShellPrefs.fromJson(json).toJson(),
  'app_theme_v1': (json) => AppThemeState.fromJson(json).toJson(),
  'theme_library_v1': (json) => ThemeLibraryState.fromJson(json).toJson(),
  'chat_backgrounds_v1': (json) => ChatBackgrounds.fromJson(json).toJson(),
  'chat_prefs_v1': (json) => ChatPrefsState.fromJson(json).toJson(),
  'media_prefs_v1': (json) => MediaPrefs.fromJson(json).toJson(),
  'link_previews_v1': (json) =>
      _splitGroups(LinkPreviewPrefs.fromJson(_joinGroups(json)).toJson()),
  'preview_templates_v1': (json) => {
    ...json,
    'imported': [
      for (final entry in json['imported']! as List<Object?>)
        if (isPreviewTemplate(entry)) entry,
    ],
  },
  'security_prefs_v1': (json) => SecurityPrefsState.fromJson(json).toJson(),
  'call_view_v1': (json) => CallViewPrefs.fromJson(json).toJson(),
  'voice_prefs_v1': (json) => VoicePrefsState.fromJson(json).toJson(),
  'activity_prefs_v1': (json) => ActivityPrefsState.fromJson(json).toJson(),
};

/// [value] as this version would store it itself; null when it cannot read
/// it. A newer Hardline may have chosen something unknown here. Stored as it
/// is, that would be replaced with the next change to anything else in the
/// same preference, and look like a change somebody made.
Object? asRead(String id, Object? value) {
  final parts = _split(id);
  if (value == null || parts == null) return value;
  final (key, field, entry) = parts;
  final rewrite = _rewritten[key];
  final path = '$key/$field';
  // The order alone names groups that are not there.
  if (rewrite == null || path == 'link_previews_v1/groupOrder') return value;
  try {
    final json = rewrite({
      ...kSyncDefaults[key]!,
      field: entry == null
          ? value
          : _creations.contains(path)
          ? [value]
          : _sets.contains(path)
          ? [entry]
          : {entry: value},
    });
    final read = json.containsKey(field)
        ? json[field]
        : kSyncDefaults[key]![field];
    return _orStays(entry == null ? read : _entries(read)[entry]);
  } catch (error) {
    debugPrint('Cannot read $id: $error');
    return null;
  }
}

/// The preferences [group] reads.
Set<String> syncedKeysOf(SyncGroup group) => {
  ...?_whole[group],
  ...?_fields[group]?.keys,
};

/// The preferences any group reads, for noticing changes.
final Set<String> kSyncedKeys = {
  for (final keys in _whole.values) ...keys,
  for (final fields in _fields.values) ...fields.keys,
};

/// Every item id of [group] but the entries of maps, which are named by
/// their map; for the test that nothing is left unsorted.
@visibleForTesting
Set<String> itemNames(SyncGroup group) => {
  ...?_whole[group],
  for (final MapEntry(:key, :value)
      in (_fields[group] ?? const <String, List<String>>{}).entries)
    for (final field in value) '$key/$field',
};

/// The value of an item that stays on this computer for now: a background
/// that is a picture on its disk.
const Object kStaysHere = _StaysHere();

class _StaysHere {
  const _StaysHere();
}

/// The settings of one group as this computer has them, by item id:
/// `<preference>`, `<preference>/<field>`, or `<preference>/<map>/<entry>`.
///
/// Null is a setting at its default, or an entry that is not there.
/// Preferences that cannot be read are left out: their defaults are not
/// something anybody chose. [alsoEntries] names map entries to report even
/// when they are gone, so that a removal is seen.
Map<String, Object?> readSyncItems(
  SharedPreferences prefs,
  SyncGroup group,
  String userId, {
  Iterable<String> alsoEntries = const [],
}) {
  final items = <String, Object?>{
    for (final key in _whole[group] ?? const <String>[])
      key: prefs.get(storedKey(key, userId)),
  };
  for (final MapEntry(:key, value: fields)
      in (_fields[group] ?? const <String, List<String>>{}).entries) {
    final json = _readObject(prefs, key, userId);
    if (json == null) continue;
    for (final field in fields) {
      final id = '$key/$field';
      final value = json.containsKey(field)
          ? json[field]
          : kSyncDefaults[key]![field];
      if (!_maps.contains(id)) {
        items[id] = _orStays(value);
        continue;
      }
      if (id != _builtInGroups) {
        for (final other in alsoEntries) {
          if (other.startsWith('$id/')) items[other] = null;
        }
      }
      for (final MapEntry(key: entry, :value) in _entries(value).entries) {
        items['$id/$entry'] = _orStays(value);
      }
    }
  }
  return items;
}

/// The entries of a map setting, of one of the [_creations] or of one of the
/// [_sets]. The built-in themes are left out: every version brings its own.
Map<String, Object?> _entries(Object? value) => switch (value) {
  final Map<Object?, Object?> map => {
    for (final e in map.entries) '${e.key}': e.value,
  },
  final List<Object?> list => {
    for (final e in list)
      if (e case {
        'id': final String id,
      } when !AppPalettes.byIdMap.containsKey(id))
        id: e
      else if (e is String)
        e: true,
  },
  _ => const {},
};

/// A picture as chat background stays. Any other background travels, without
/// the path of a picture chosen before it.
Object? _orStays(Object? value) {
  if (value is! Map || value['image'] is! String) return value;
  if (value['kind'] == ChatBackdrop.image.name) return kStaysHere;
  return {...value}..remove('image');
}

/// Whether [name] is a field whose entries are settings of their own.
@visibleForTesting
bool isMapField(String name) => _maps.contains(name);

/// The kind of thing an entry [id] is, such as a trusted site:
/// `security_prefs_v1/trustedSites`.
String entryKind(String id) => id.split('/').take(2).join('/');

/// Whether [id] is something every Hardline of this version has. A copy that
/// lacks it is from an older one.
bool isBuiltIn(String id) => id.startsWith('$_builtInGroups/');

/// Whether [id] is one entry of a map, such as one trusted site.
bool isMapEntry(String id) => _split(id)?.$3 != null;

/// Whether [id] is something somebody made: a theme, a preview template, or
/// the sites they allow and block, or that their template is off.
bool isCreation(String id) =>
    {..._creations, _mySites}.any((c) => id.startsWith('$c/')) ||
    id.startsWith('$_disabledTemplates/') &&
        !builtInTemplateSources.containsKey(
          id.substring(_disabledTemplates.length + 1),
        );

/// Whether [value] is of a type this item can hold.
bool fitsItem(String id, Object? value) {
  if (value == null) return true;
  final type = kTransferableSettings[id] ?? kAccountSettings[id];
  if (type != null) return settingFits(value, type);
  final parts = _split(id);
  if (parts == null) return false;
  final (key, field, entry) = parts;
  // A picture is a path on the computer that sent it.
  if (_orStays(value) == kStaysHere) return false;
  if (_creations.contains('$key/$field')) {
    return value is Map && value['id'] == entry;
  }
  if (_sets.contains('$key/$field')) return value == true;
  if (entry != null) return true;
  final normal = kSyncDefaults[key]?[field];
  return switch (normal) {
    null => value is String,
    num() => value is num,
    bool() => value is bool,
    String() => value is String,
    List() => value is List,
    Map() => value is Map,
    _ => false,
  };
}

/// Writes [items] into [prefs], leaving every other field as it is. Returns
/// the preference keys written, with the account for those that have one.
Set<String> writeSyncItems(
  SharedPreferences prefs,
  Map<String, Object?> items,
  String userId,
) {
  final written = <String>{};
  final objects = <String, Map<String, Object?>>{};
  for (final MapEntry(key: id, :value) in items.entries) {
    final parts = _split(id);
    if (parts == null) {
      writePref(prefs, storedKey(id, userId), value);
      written.add(storedKey(id, userId));
      continue;
    }
    final (key, field, entry) = parts;
    // Not both: a missing version says how old the rest is.
    final json = objects[key] ??= switch (_readObject(prefs, key, userId)) {
      final stored? when stored.isNotEmpty => {...stored},
      _ => {...kSyncDefaults[key]!},
    };
    if (entry == null) {
      if (value == null) {
        json.remove(field);
      } else {
        json[field] = value;
      }
    } else if (_creations.contains('$key/$field')) {
      final list = [...?json[field] as List<Object?>?];
      final at = list.indexWhere((e) => e is Map && e['id'] == entry);
      if (at >= 0) list.removeAt(at);
      if (value != null) list.insert(at < 0 ? list.length : at, value);
      json[field] = list;
    } else if (_sets.contains('$key/$field')) {
      final ids = [...?json[field] as List<Object?>?]..remove(entry);
      if (value != null) ids.add(entry);
      json[field] = ids;
    } else {
      final map = {..._entries(json[field])};
      if (value == null) {
        map.remove(entry);
      } else {
        map[entry] = value;
      }
      json[field] = map;
    }
  }
  for (final MapEntry(:key, :value) in objects.entries) {
    writePref(prefs, storedKey(key, userId), switch (key) {
      _ when _idLists.contains(key) => _ordered(value),
      'link_previews_v1' => jsonEncode(_joinGroups(value)),
      _ => jsonEncode(value),
    });
    written.add(storedKey(key, userId));
  }
  return written;
}

/// The ids of one of the [_idLists] in their order. One the order lacks was
/// added elsewhere at the same time and goes to the end.
List<String>? _ordered(Map<String, Object?> json) {
  final ids = {...json['entries']! as List<Object?>}.cast<String>();
  final order = json['order'];
  final list = {
    if (order is List)
      for (final id in order)
        if (ids.contains(id)) id as String,
    ...ids,
  };
  return list.isEmpty ? null : list.toList();
}

/// Whether [value] is what Hardline comes with for the item [id].
bool isUntouched(String id, Object? value) {
  if (value == null || cameWithUpdate(id, value)) return true;
  if (isBuiltIn(id) || isMapEntry(id)) return false;
  final [key, ...field] = id.split('/');
  final normal = field.isEmpty ? null : kSyncDefaults[key]?[field.single];
  return fingerprint(value) == fingerprint(normal);
}

/// A short stand-in for [value], equal for equal settings however they were
/// written: field order and `3` against `3.0` do not count.
String fingerprint(Object? value) {
  Object? plain(Object? v) => switch (v) {
    final double d when d.isFinite && d == d.truncateToDouble() => d.toInt(),
    final Map<Object?, Object?> map => {
      for (final key in map.keys.map((k) => '$k').toList()..sort())
        key: plain(map[key]),
    },
    final List<Object?> list => [for (final e in list) plain(e)],
    _ => v,
  };
  if (value == kStaysHere) return 'here';
  Object? parsed = value;
  if (value is String && value.startsWith('{')) {
    try {
      parsed = jsonDecode(value);
    } on FormatException {
      // Compared as the text it is.
    }
  }
  final digest = sha256.convert(utf8.encode(jsonEncode(plain(parsed))));
  return base64Encode(digest.bytes.sublist(0, 12));
}

/// The settings of [group] that all accounts here share and that sync can
/// change, but for those at their default.
Map<String, Object?> sharedSettings(
  SharedPreferences prefs,
  SyncGroup group,
  String userId,
) => {
  for (final MapEntry(key: id, :value) in readSyncItems(
    prefs,
    group,
    userId,
  ).entries)
    if (id.split('/').first case final key
        when value != null &&
            value != kStaysHere &&
            kTransferableSettings.containsKey(key) &&
            prefs.containsKey(key))
      id: value,
};

/// Puts [items] in the place of all [sharedSettings] of [group].
void replaceSharedSettings(
  SharedPreferences prefs,
  SyncGroup group,
  String userId,
  Map<String, Object?> items,
) => writeSyncItems(prefs, {
  for (final id in sharedSettings(prefs, group, userId).keys) id: null,
  ...items,
}, userId);

/// Where preference [key] is stored for [userId].
String storedKey(String key, String userId) =>
    kAccountSettings.containsKey(key) ? '$key:$userId' : key;

/// Preference, field and map entry of [id]; null for a whole preference. The
/// entry may hold slashes itself: user ids can.
(String, String, String?)? _split(String id) {
  final first = id.indexOf('/');
  if (first < 0) return null;
  final second = id.indexOf('/', first + 1);
  return second < 0
      ? (id.substring(0, first), id.substring(first + 1), null)
      : (
          id.substring(0, first),
          id.substring(first + 1, second),
          id.substring(second + 1),
        );
}

/// Null when something is stored that is not a JSON object.
Map<String, Object?>? _readObject(
  SharedPreferences prefs,
  String key,
  String userId,
) {
  final raw = prefs.get(storedKey(key, userId));
  if (raw == null) return const {};
  if (_idLists.contains(key)) {
    return raw is List ? {'entries': raw, 'order': raw} : null;
  }
  if (raw is! String) return null;
  try {
    final json = jsonDecode(raw);
    if (json is! Map<String, Object?>) return null;
    return key == 'link_previews_v1' ? _splitGroups(json) : json;
  } on FormatException {
    return null;
  }
}

/// Stores [value] under [key]; null removes it. False when that failed.
///
/// The value is readable from [prefs] at once; only the disk comes later.
Future<bool> writePref(SharedPreferences prefs, String key, Object? value) {
  final Future<bool> done = switch (value) {
    null => prefs.remove(key),
    final String s => prefs.setString(key, s),
    final bool b => prefs.setBool(key, b),
    final num n => prefs.setInt(key, n.toInt()),
    final List<Object?> list => prefs.setStringList(key, list.cast<String>()),
    _ => Future.value(false),
  };
  return done.catchError((Object error) {
    debugPrint('Could not store $key: $error');
    return false;
  });
}
