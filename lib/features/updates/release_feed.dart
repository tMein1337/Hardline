// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'release_version.dart';
import '../../l10n/l10n.dart';

/// Which releases a user is offered.
enum UpdateChannel {
  /// Final releases only.
  stable,

  /// Final releases and anything marked as a pre-release on GitHub.
  preRelease;

  String get label => switch (this) {
    UpdateChannel.stable => l10n.stable,
    UpdateChannel.preRelease => l10n.updateChannelPreReleases,
  };
}

/// One downloadable file attached to a release.
@immutable
class ReleaseAsset {
  const ReleaseAsset({required this.name, required this.url, this.size});

  final String name;
  final Uri url;
  final int? size;
}

/// One GitHub release, reduced to what the updater needs.
@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.tag,
    required this.pageUrl,
    required this.preRelease,
    this.title,
    this.notes,
    this.publishedAt,
    this.assets = const [],
  });

  final ReleaseVersion version;
  final String tag;
  final Uri pageUrl;

  /// GitHub's own pre-release flag, which is what the channel keys off. A tag
  /// with a SemVer pre-release suffix counts as one too, in case the flag was
  /// forgotten when publishing.
  final bool preRelease;

  final String? title;

  /// The release notes, as written on the release page (Markdown).
  final String? notes;
  final DateTime? publishedAt;
  final List<ReleaseAsset> assets;

  ReleaseAsset? asset(String name) {
    for (final asset in assets) {
      if (asset.name == name) return asset;
    }
    return null;
  }

  /// Every release since 0.4.0 carries one combined checksum file.
  static const checksumsAssetName = 'SHA256SUMS.txt';

  /// The maintainer's SSH signature over [checksumsAssetName]; see
  /// `release_signature.dart`.
  static const checksumsSignatureAssetName = 'SHA256SUMS.txt.sig';

  /// The Inno Setup installer, as `tool/hardline.iss` names it.
  String get windowsSetupName => 'hardline-$version-windows-setup.exe';

  /// The disk image, as `tool/package_macos_release.sh` names it.
  String get macosImageName => 'hardline-$version-macos.dmg';
}

/// Where release downloads are allowed to come from.
///
/// The asset URLs come out of an API response, so they are checked rather than
/// trusted: only this repository's own release downloads are fetched. GitHub
/// redirects those to its storage host, which the HTTP client follows.
const kReleaseDownloadPrefix =
    'https://github.com/tmein1337/hardline/releases/download/';

/// Turns the JSON from `GET /repos/{owner}/{repo}/releases` into releases.
///
/// Tolerant of anything: drafts, tags that are not versions and malformed
/// entries are skipped, not thrown about. A broken entry on the release page
/// must not stop the app from finding the good ones.
List<ReleaseInfo> parseReleases(Object? json) {
  if (json is! List) return const [];
  final releases = <ReleaseInfo>[];
  for (final entry in json) {
    if (entry is! Map) continue;
    if (entry['draft'] == true) continue;
    final tag = entry['tag_name'];
    final page = entry['html_url'];
    if (tag is! String || page is! String) continue;
    final version = ReleaseVersion.tryParse(tag);
    final pageUrl = Uri.tryParse(page);
    if (version == null || pageUrl == null) continue;

    final assets = <ReleaseAsset>[];
    final rawAssets = entry['assets'];
    if (rawAssets is List) {
      for (final raw in rawAssets) {
        if (raw is! Map) continue;
        final name = raw['name'];
        final url = raw['browser_download_url'];
        if (name is! String || url is! String) continue;
        if (!url.toLowerCase().startsWith(kReleaseDownloadPrefix)) continue;
        final uri = Uri.tryParse(url);
        if (uri == null) continue;
        final size = raw['size'];
        assets.add(
          ReleaseAsset(name: name, url: uri, size: size is int ? size : null),
        );
      }
    }

    final name = entry['name'];
    final body = entry['body'];
    final published = entry['published_at'];
    releases.add(
      ReleaseInfo(
        version: version,
        tag: tag,
        pageUrl: pageUrl,
        preRelease: entry['prerelease'] == true || version.isPreRelease,
        title: name is String && name.trim().isNotEmpty ? name.trim() : null,
        notes: body is String && body.trim().isNotEmpty ? body.trim() : null,
        publishedAt: published is String ? DateTime.tryParse(published) : null,
        assets: assets,
      ),
    );
  }
  return releases;
}

/// The newest release the channel offers that is newer than [current], or
/// null when the running build is up to date.
ReleaseInfo? newestUpdate(
  List<ReleaseInfo> releases, {
  required ReleaseVersion current,
  required UpdateChannel channel,
}) {
  ReleaseInfo? best;
  for (final release in releases) {
    if (release.preRelease && channel == UpdateChannel.stable) continue;
    if (!(release.version > current)) continue;
    if (best == null || release.version > best.version) best = release;
  }
  return best;
}

/// Reads a `sha256sum`-style file into file name → lowercase hex digest.
///
/// Accepts both separators `sha256sum` writes (two spaces, or space-asterisk
/// for binary mode) and ignores anything that is not a 64-digit hex digest.
Map<String, String> parseChecksums(String text) {
  final sums = <String, String>{};
  final line = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$');
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final match = line.firstMatch(raw);
    if (match == null) continue;
    sums[match.group(2)!] = match.group(1)!.toLowerCase();
  }
  return sums;
}
