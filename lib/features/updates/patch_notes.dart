// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The short “Quick patch notes” list at the top of each release, and the
/// lists bundled for releases published before there was one.
library;

import 'release_feed.dart';
import 'release_version.dart';

/// The bullets under a “Quick patch notes” heading in [body], up to the next
/// heading. Empty when there is no such heading.
List<String> quickPatchNotes(String? body) {
  if (body == null) return const [];
  final lines = body.split(RegExp(r'\r?\n'));
  final start = lines.indexWhere(
    (line) => RegExp(
      r'^\s*#{1,6}\s*quick patch notes\s*$',
      caseSensitive: false,
    ).hasMatch(line),
  );
  if (start < 0) return const [];
  final bullets = <String>[];
  for (final line in lines.skip(start + 1)) {
    if (RegExp(r'^\s*#{1,6}\s').hasMatch(line) || line.trim() == '---') break;
    final bullet = RegExp(r'^\s*[-*+]\s+(.+)$').firstMatch(line);
    if (bullet != null) {
      bullets.add(_plain(bullet[1]!));
    } else if (bullets.isNotEmpty &&
        line.trim().isNotEmpty &&
        line.startsWith(' ')) {
      // A bullet wrapped onto the next line.
      bullets[bullets.length - 1] = '${bullets.last} ${_plain(line.trim())}';
    }
  }
  return bullets;
}

/// Markdown emphasis, code and links reduced to their text.
String _plain(String text) => text
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'\*\*|__|`'), '')
    .trim();

/// For releases from before “Quick patch notes”, keyed by version: every
/// release published without such a list has one here.
const kBundledPatchNotes = <String, List<String>>{
  '0.5.0': [
    'Updates from inside the app, installed with one click on Windows',
    'Calls connect in the released macOS app',
    'Joining an encrypted call is quicker',
    'The Nix package builds against your own nixpkgs',
  ],
  '0.4.0': [
    'Replies, editing your own messages and reactions',
    'Messages are written in Markdown',
    'Desktop notifications',
    'Screen sharing under Wayland on Linux',
    'First release for NixOS',
  ],
  '0.3.0': [
    'Rooms and spaces can be run from the app: settings, members, roles',
    'Spaces nest inside spaces',
    'The noise gate actually gates',
    'All global hotkeys go through one registry',
  ],
  '0.2.1': [
    'Spaces open to an overview of their rooms',
    'Create rooms and spaces, register an account',
    'Mentions with @ completion',
    'An image viewer and a text size setting',
  ],
  '0.3.0-macos': [
    'The first build for macOS, one app for Apple silicon and Intel',
    'Same app code as 0.3.0',
  ],
  '0.2.0': [
    'A call interface',
    'Several screen shares at once',
    'An always-on-top call overlay',
  ],
  '0.1.1': [
    'Starts on a clean Windows, without installing the Visual C++ runtime',
    'A Windows installer, next to the portable zip',
  ],
  '0.1.0': [
    'First public release, for Windows',
    'Spaces, rooms, messages and file attachments',
    'Voice and video calls with screen sharing, in encrypted rooms too',
    'Themes you can edit, with three built in',
  ],
};

/// What [release] says about itself: its own list, or the bundled one.
List<String> patchNotesFor(ReleaseInfo release) {
  final own = quickPatchNotes(release.notes);
  if (own.isNotEmpty) return own;
  return kBundledPatchNotes[_plainVersion(release.version)] ?? const [];
}

String _plainVersion(ReleaseVersion v) =>
    '${v.major}.${v.minor}.${v.patch}'
    '${v.preRelease.isEmpty ? '' : '-${v.preRelease.join('.')}'}';

/// The releases between [current] and [target], newest first, with their
/// notes: what [target] adds (when newer) or takes away (when older).
({bool newer, List<(ReleaseInfo, List<String>)> steps}) compareReleases(
  List<ReleaseInfo> releases, {
  required ReleaseVersion current,
  required ReleaseInfo target,
}) {
  final newer = target.version > current;
  final between = [
    for (final release in releases)
      if (newer
          ? release.version > current && !(release.version > target.version)
          : !(release.version > current) &&
                release.version > target.version &&
                release.version.compareTo(current) != 0)
        release,
  ]..sort((a, b) => b.version.compareTo(a.version));
  // Going back, the installed version's own notes are what goes missing.
  if (!newer) {
    final installed = releases
        .where((r) => r.version.compareTo(current) == 0)
        .firstOrNull;
    if (installed != null) between.insert(0, installed);
  }
  return (
    newer: newer,
    steps: [for (final r in between) (r, patchNotesFor(r))],
  );
}
