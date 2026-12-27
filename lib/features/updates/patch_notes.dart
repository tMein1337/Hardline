// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The short “Quick patch notes” list at the top of each release, and the
/// lists bundled for releases published before there was one.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'release_feed.dart';
import 'release_version.dart';
import '../../l10n/l10n.dart';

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
Map<String, List<String>> get kBundledPatchNotes => <String, List<String>>{
  '0.5.0': [
    l10n.updatesInsideAppInstalled,
    l10n.callsConnectReleasedMacOS,
    l10n.joiningEncryptedCallQuicker,
    l10n.nixPackageBuildsAgainst,
  ],
  '0.4.0': [
    l10n.repliesEditingOwnMessages,
    l10n.messagesWrittenMarkdown,
    l10n.desktopNotifications,
    l10n.screenSharingUnderWayland,
    l10n.firstReleaseNixOS,
  ],
  '0.3.0': [
    l10n.roomsSpacesCanRun,
    l10n.spacesNestInsideSpaces,
    l10n.noiseGateActuallyGates,
    l10n.allGlobalHotkeysGo,
  ],
  '0.2.1': [
    l10n.spacesOpenOverviewTheir,
    l10n.createRoomsSpacesRegister,
    l10n.mentionsCompletion,
    l10n.imageViewerTextSize,
  ],
  '0.3.0-macos': [l10n.patchMacosFirstBuild, l10n.patchMacosSameCode],
  '0.2.0': [
    l10n.callInterface,
    l10n.severalScreenSharesOnce,
    l10n.alwaysTopCallOverlay,
  ],
  '0.1.1': [l10n.patchCleanWindows, l10n.patchWindowsInstaller],
  '0.1.0': [
    l10n.patchFirstPublicRelease,
    l10n.patchSpacesRoomsMessages,
    l10n.patchCallsScreenSharing,
    l10n.patchEditableThemes,
  ],
};

/// What [release] says about itself: its own list, or the bundled one.
List<String> patchNotesFor(ReleaseInfo release) {
  final own = quickPatchNotes(release.notes);
  if (own.isNotEmpty) return own;
  return kBundledPatchNotes[_plainVersion(release.version)] ?? const [];
}

/// What the installed version [current] brought: its release among [releases],
/// null while that is not known, and its list.
///
/// Before a check in this run that is the list [saved] by an earlier one, or
/// a bundled one.
({ReleaseInfo? release, List<String> notes}) installedPatchNotes(
  List<ReleaseInfo> releases,
  ReleaseVersion current, {
  Map<String, List<String>> saved = const {},
}) {
  final release = releases
      .where((r) => r.version.compareTo(current) == 0)
      .firstOrNull;
  return (
    release: release,
    notes: release != null
        ? patchNotesFor(release)
        : saved[_plainVersion(current)] ??
              kBundledPatchNotes[_plainVersion(current)] ??
              const [],
  );
}

const _savedKey = 'patch_notes_v1';

/// Keeps the lists of [releases]. The check that finds an update runs in the
/// version before it, so this is how the new version knows what it brought
/// right after the restart, and offline. Lists kept earlier stay: a check only
/// returns the newest releases, and the installed one may be older.
Future<void> savePatchNotes(
  SharedPreferences prefs,
  List<ReleaseInfo> releases,
) async {
  final json = jsonEncode({
    ...savedPatchNotes(prefs),
    for (final release in releases)
      if (quickPatchNotes(release.notes) case final notes when notes.isNotEmpty)
        _plainVersion(release.version): notes,
  });
  if (json != prefs.getString(_savedKey)) {
    await prefs.setString(_savedKey, json);
  }
}

/// The lists kept by [savePatchNotes], by version.
Map<String, List<String>> savedPatchNotes(SharedPreferences prefs) {
  final raw = prefs.getString(_savedKey);
  if (raw == null) return const {};
  try {
    return {
      for (final MapEntry(:key, :value)
          in (jsonDecode(raw) as Map<String, Object?>).entries)
        key: (value as List<Object?>).cast<String>().toList(),
    };
  } catch (_) {
    // Unreadable: the next check writes it anew.
    return const {};
  }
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
