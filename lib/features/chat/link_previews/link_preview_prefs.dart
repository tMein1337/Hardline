// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import 'site_groups.dart';
import '../../../l10n/l10n.dart';

/// Where a link preview comes from.
enum PreviewSource {
  homeserver,
  loadMyself,
  off;

  const PreviewSource();

  String get label => switch (this) {
    PreviewSource.homeserver => l10n.viaHomeserver,
    PreviewSource.loadMyself => l10n.loadMyself,
    PreviewSource.off => l10n.off,
  };
}

@immutable
class LinkPreviewPrefs {
  const LinkPreviewPrefs({
    this.normalRooms = PreviewSource.homeserver,
    this.encryptedRooms = PreviewSource.off,
    this.fallback = false,
    this.allowUnlisted = false,
    this.groups = builtInSiteGroups,
    this.hidden = const {},
  });

  /// Rooms without end-to-end encryption.
  final PreviewSource normalRooms;

  /// Off by default: asking the homeserver would hand it the URL, which the
  /// encryption was keeping from it.
  final PreviewSource encryptedRooms;

  /// Load it myself when the homeserver has no preview. Off by default: it
  /// shows the site this computer's address.
  final bool fallback;

  /// Sites in no active group: load them (true) or not.
  final bool allowUnlisted;

  /// Highest first.
  final List<SiteGroup> groups;

  /// Messages whose previews were closed with ×.
  final Set<String> hidden;

  /// Everything that decides whether and from where a preview is loaded —
  /// all of it but [hidden], compared by value (the group list by identity,
  /// which every change to it replaces). The loading providers watch this, so
  /// closing one preview does not reload every other one — or, when loading
  /// them here, contact every site again.
  Object get fetchSettings =>
      (normalRooms, encryptedRooms, fallback, allowUnlisted, groups);

  PreviewSource sourceFor({required bool encrypted}) =>
      encrypted ? encryptedRooms : normalRooms;

  LinkPreviewPrefs copyWith({
    PreviewSource? normalRooms,
    PreviewSource? encryptedRooms,
    bool? fallback,
    bool? allowUnlisted,
    List<SiteGroup>? groups,
    Set<String>? hidden,
  }) => LinkPreviewPrefs(
    normalRooms: normalRooms ?? this.normalRooms,
    encryptedRooms: encryptedRooms ?? this.encryptedRooms,
    fallback: fallback ?? this.fallback,
    allowUnlisted: allowUnlisted ?? this.allowUnlisted,
    groups: groups ?? this.groups,
    hidden: hidden ?? this.hidden,
  );

  Map<String, Object?> toJson() => {
    'normal': normalRooms.name,
    'encrypted': encryptedRooms.name,
    'fallback': fallback,
    'allowUnlisted': allowUnlisted,
    // Built-ins by id with their switch; the rest whole.
    'groups': [
      for (final group in groups)
        group.builtIn
            ? {'id': group.id, 'enabled': group.enabled, 'builtIn': true}
            : group.toJson(),
    ],
    'hidden': hidden.toList(),
  };

  static LinkPreviewPrefs fromJson(Object? json) {
    if (json is! Map) return const LinkPreviewPrefs();
    final sources = PreviewSource.values.asNameMap();
    final builtIns = {for (final g in builtInSiteGroups) g.id: g};
    final groups = <SiteGroup>[];
    final raw = json['groups'];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        if (entry['builtIn'] == true) {
          final base = builtIns.remove(entry['id']);
          if (base != null) {
            groups.add(base.copyWith(enabled: entry['enabled'] != false));
          }
        } else if (SiteGroup.fromJson(entry) case final group?) {
          if (!builtIns.containsKey(group.id)) groups.add(group);
        }
      }
    }
    // Groups added to Hardline after these settings were saved go last.
    groups.addAll(builtIns.values);
    final hidden = json['hidden'];
    return LinkPreviewPrefs(
      normalRooms: sources[json['normal']] ?? PreviewSource.homeserver,
      encryptedRooms: sources[json['encrypted']] ?? PreviewSource.off,
      fallback: json['fallback'] == true,
      allowUnlisted: json['allowUnlisted'] == true,
      groups: groups,
      hidden: {
        if (hidden is List)
          for (final id in hidden)
            if (id is String) id,
      },
    );
  }
}

class LinkPreviewPrefsController extends Notifier<LinkPreviewPrefs> {
  static const _key = 'link_previews_v1';

  /// Closed previews kept at most; the oldest are forgotten first.
  static const _maxHidden = 2000;

  @override
  LinkPreviewPrefs build() {
    final raw = ref.watch(prefsProvider).getString(_key);
    if (raw == null) return const LinkPreviewPrefs();
    try {
      return LinkPreviewPrefs.fromJson(jsonDecode(raw));
    } catch (_) {
      return const LinkPreviewPrefs();
    }
  }

  void update(LinkPreviewPrefs Function(LinkPreviewPrefs) change) {
    state = change(state);
    unawaited(
      ref.read(prefsProvider).setString(_key, jsonEncode(state.toJson())),
    );
  }

  void hide(String eventId) => update((p) {
    final hidden = [...p.hidden, eventId];
    final kept = hidden.length > _maxHidden
        ? hidden.sublist(hidden.length - _maxHidden)
        : hidden;
    return p.copyWith(hidden: kept.toSet());
  });

  void toggleGroup(String id, bool enabled) => update(
    (p) => p.copyWith(
      groups: [
        for (final group in p.groups)
          group.id == id ? group.copyWith(enabled: enabled) : group,
      ],
    ),
  );

  void moveGroup(String id, int delta) => update((p) {
    final groups = [...p.groups];
    final from = groups.indexWhere((g) => g.id == id);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= groups.length) return p;
    groups.insert(to, groups.removeAt(from));
    return p.copyWith(groups: groups);
  });

  /// Adds [group], read from a group file, above every other group so it
  /// decides first. Returns the group as added.
  SiteGroup importGroup(String source) {
    final group = parseSiteGroupFile(
      source,
      id: 'user-${DateTime.now().microsecondsSinceEpoch}',
    );
    update((p) => p.copyWith(groups: [group, ...p.groups]));
    return group;
  }

  /// Removes a group the user added. Built-ins stay; they can be switched
  /// off instead.
  void removeGroup(String id) => update(
    (p) => p.copyWith(
      groups: [
        for (final group in p.groups)
          if (group.id != id || group.builtIn) group,
      ],
    ),
  );

  /// Allows or blocks [domain] in "My sites", which is made on first use and
  /// put at the top so the choice wins over every other group.
  void addSite(String domain, {required bool allow}) => update((p) {
    final site = domain.trim().toLowerCase();
    if (site.isEmpty) return p;
    final groups = [...p.groups];
    var index = groups.indexWhere((g) => g.id == kMySitesId);
    if (index < 0) {
      groups.insert(0, SiteGroup(id: kMySitesId, name: l10n.mySites));
      index = 0;
    }
    final mine = groups[index];
    groups[index] = SiteGroup(
      id: mine.id,
      name: mine.name,
      allow: [...mine.allow.where((d) => d != site), if (allow) site],
      block: [...mine.block.where((d) => d != site), if (!allow) site],
      enabled: true,
    );
    return p.copyWith(groups: groups);
  });
}

final linkPreviewPrefsProvider =
    NotifierProvider<LinkPreviewPrefsController, LinkPreviewPrefs>(
      LinkPreviewPrefsController.new,
    );
