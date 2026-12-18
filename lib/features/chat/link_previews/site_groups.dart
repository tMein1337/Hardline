// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import '../../../l10n/l10n.dart';

/// Whether a group lets its sites be loaded, keeps them out, or both.
enum SiteGroupKind {
  allow,
  block,
  mixed;

  const SiteGroupKind();

  String get label => switch (this) {
    SiteGroupKind.allow => l10n.allow,
    SiteGroupKind.block => l10n.block,
    SiteGroupKind.mixed => l10n.mixed,
  };
}

/// A named list of sites for previews this computer loads itself.
///
/// A domain matches itself and its subdomains. Inside a group a blocked site
/// wins over an allowed one; between groups the higher one wins.
@immutable
class SiteGroup {
  const SiteGroup({
    required this.id,
    required this.name,
    this.allow = const [],
    this.block = const [],
    this.enabled = true,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final List<String> allow;
  final List<String> block;
  final bool enabled;
  final bool builtIn;

  /// [name] as shown: a built-in group is named in the app's language, an
  /// imported one as its file says.
  String get label => !builtIn
      ? name
      : switch (id) {
          'trackers' => l10n.ipLoggersTrackers,
          'shorteners' => l10n.linkShorteners,
          'code' => l10n.codeHosting,
          'docs' => l10n.developerDocs,
          'media' => l10n.videoMusic,
          'reference' => l10n.reference,
          'news' => l10n.news,
          'gaming' => l10n.gaming,
          'social' => l10n.social,
          _ => name,
        };

  SiteGroupKind get kind => allow.isEmpty
      ? SiteGroupKind.block
      : block.isEmpty
      ? SiteGroupKind.allow
      : SiteGroupKind.mixed;

  int get size => allow.length + block.length;

  /// True to allow, false to block, null when the group does not name [host].
  bool? decide(String host) {
    if (block.any((domain) => matchesDomain(host, domain))) return false;
    if (allow.any((domain) => matchesDomain(host, domain))) return true;
    return null;
  }

  SiteGroup copyWith({bool? enabled}) => SiteGroup(
    id: id,
    name: name,
    allow: allow,
    block: block,
    enabled: enabled ?? this.enabled,
    builtIn: builtIn,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (allow.isNotEmpty) 'allow': allow,
    if (block.isNotEmpty) 'block': block,
    'enabled': enabled,
  };

  static SiteGroup? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || name is! String || id.isEmpty) return null;
    List<String> domains(Object? list) => [
      if (list is List)
        for (final entry in list)
          if (entry is String && entry.trim().isNotEmpty)
            entry.trim().toLowerCase(),
    ];
    return SiteGroup(
      id: id,
      name: name,
      allow: domains(json['allow']),
      block: domains(json['block']),
      enabled: json['enabled'] != false,
    );
  }
}

/// The id of the group right-clicking a link adds to.
const kMySitesId = 'my-sites';

/// File ending for exported groups.
const kSiteGroupExtension = '.hlsites.json';

/// Largest group file read.
const kMaxSiteGroupBytes = 256 * 1024;

class SiteGroupFileException implements Exception {
  const SiteGroupFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A group as a file to share: name and the two lists, nothing else.
String siteGroupFile(SiteGroup group) =>
    const JsonEncoder.withIndent('  ').convert({
      'format': 'hardline-site-group',
      'version': 1,
      'name': group.name,
      if (group.allow.isNotEmpty) 'allow': group.allow,
      if (group.block.isNotEmpty) 'block': group.block,
    });

/// Reads a group file. The group gets [id]; it is never a built-in.
SiteGroup parseSiteGroupFile(String source, {required String id}) {
  final Object? json;
  try {
    json = jsonDecode(source);
  } on FormatException {
    throw SiteGroupFileException(l10n.fileNotSiteGroup);
  }
  if (json is! Map || json['format'] != 'hardline-site-group') {
    throw SiteGroupFileException(l10n.fileNotSiteGroup);
  }
  final version = json['version'];
  if (version is! int || version > 1) {
    throw SiteGroupFileException(l10n.groupMadeNewerHardline);
  }
  final name = json['name'];
  final group = SiteGroup.fromJson({
    'id': id,
    'name': name is String && name.trim().isNotEmpty
        ? name.trim()
        : l10n.importedSites,
    'allow': json['allow'],
    'block': json['block'],
  });
  if (group == null || group.size == 0) {
    throw SiteGroupFileException(l10n.groupNamesNoSites);
  }
  return group;
}

/// [host] is [domain] or one of its subdomains.
///
/// A trailing dot is ignored on both: `grabify.link.` is the fully qualified
/// spelling of `grabify.link`, resolves to the same site, and must not slip
/// past a block list that names it without the dot.
bool matchesDomain(String host, String domain) {
  final h = _withoutTrailingDots(host.toLowerCase());
  final d = _withoutTrailingDots(domain.toLowerCase());
  if (h.isEmpty || d.isEmpty) return false;
  return h == d || h.endsWith('.$d');
}

String _withoutTrailingDots(String name) {
  var end = name.length;
  while (end > 0 && name[end - 1] == '.') {
    end--;
  }
  return name.substring(0, end);
}

/// Whether a preview of [host] may be loaded by this computer: the first
/// enabled group that names it decides; otherwise [allowUnlisted].
({bool allowed, SiteGroup? group}) decideSite(
  String host,
  List<SiteGroup> groups, {
  required bool allowUnlisted,
}) {
  for (final group in groups) {
    if (!group.enabled) continue;
    if (group.decide(host) case final verdict?) {
      return (allowed: verdict, group: group);
    }
  }
  return (allowed: allowUnlisted, group: null);
}

/// The groups Hardline comes with, highest first. Built-ins cannot be edited;
/// they can be switched off and moved.
const builtInSiteGroups = <SiteGroup>[
  SiteGroup(
    id: 'trackers',
    name: 'IP loggers and trackers',
    builtIn: true,
    block: [
      'grabify.link', 'iplogger.org', 'iplogger.com', 'iplogger.ru', //
      '2no.co', 'yip.su', 'blasze.com', 'bmwforum.co', 'leancoding.co',
      'spottyfly.com', 'stopify.co', 'joinmy.site', 'curiouscat.club',
    ],
  ),
  SiteGroup(
    id: 'shorteners',
    name: 'Link shorteners',
    builtIn: true,
    block: [
      'bit.ly', 'tinyurl.com', 't.co', 'goo.gl', 'ow.ly', 'is.gd', //
      'buff.ly', 'rebrand.ly', 'cutt.ly', 'shorturl.at',
    ],
  ),
  SiteGroup(
    id: 'code',
    name: 'Code hosting',
    builtIn: true,
    allow: [
      'github.com', 'gitlab.com', 'codeberg.org', 'bitbucket.org', //
      'sourceforge.net', 'sr.ht',
    ],
  ),
  SiteGroup(
    id: 'docs',
    name: 'Developer docs',
    builtIn: true,
    allow: [
      'docs.flutter.dev', 'api.flutter.dev', 'pub.dev', //
      'developer.mozilla.org', 'docs.python.org', 'learn.microsoft.com',
      'doc.rust-lang.org', 'spec.matrix.org', 'matrix.org', 'nixos.org',
      'wiki.archlinux.org', 'stackoverflow.com',
    ],
  ),
  SiteGroup(
    id: 'media',
    name: 'Video and music',
    builtIn: true,
    allow: [
      'youtube.com', 'youtu.be', 'twitch.tv', 'vimeo.com', //
      'soundcloud.com', 'open.spotify.com', 'bandcamp.com',
    ],
  ),
  SiteGroup(
    id: 'reference',
    name: 'Reference',
    builtIn: true,
    allow: [
      'wikipedia.org', 'wiktionary.org', 'archive.org', //
      'openstreetmap.org',
    ],
  ),
  SiteGroup(
    id: 'news',
    name: 'News',
    builtIn: true,
    allow: [
      'heise.de', 'golem.de', 'theverge.com', 'arstechnica.com', //
      'bbc.co.uk', 'tagesschau.de', 'spiegel.de',
    ],
  ),
  SiteGroup(
    id: 'gaming',
    name: 'Gaming',
    builtIn: true,
    allow: [
      'store.steampowered.com', 'steamcommunity.com', 'itch.io', //
      'gog.com', 'epicgames.com',
    ],
  ),
  SiteGroup(
    id: 'social',
    name: 'Social',
    builtIn: true,
    enabled: false,
    allow: [
      'reddit.com', 'x.com', 'twitter.com', 'mastodon.social', //
      'bsky.app', 'instagram.com',
    ],
  ),
];
