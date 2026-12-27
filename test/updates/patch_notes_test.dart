// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/updates/patch_notes.dart';
import 'package:hardline/features/updates/release_feed.dart';
import 'package:hardline/features/updates/release_version.dart';

ReleaseInfo release(String version, {String? notes}) => ReleaseInfo(
  version: ReleaseVersion.tryParse(version)!,
  tag: 'v$version',
  pageUrl: Uri.parse(
    'https://github.com/tMein1337/Hardline/releases/v$version',
  ),
  preRelease: false,
  notes: notes,
);

void main() {
  test('reads the bullets under Quick patch notes only', () {
    const body = '''
# Hardline 0.6.0

## Quick patch notes

- New card design (**Simple** and Information-rich)
- Search with `Ctrl+K`, see [the docs](https://example.org)
  and more
* Link previews

## New

- Not a patch note
''';
    expect(quickPatchNotes(body), [
      'New card design (Simple and Information-rich)',
      'Search with Ctrl+K, see the docs and more',
      'Link previews',
    ]);
    expect(quickPatchNotes('# Hardline 0.4.0\n\n- something'), isEmpty);
    expect(quickPatchNotes(null), isEmpty);
  });

  test('older releases fall back to the bundled lists', () {
    expect(
      patchNotesFor(release('0.4.0', notes: '# Hardline 0.4.0')),
      kBundledPatchNotes['0.4.0'],
    );
    expect(patchNotesFor(release('0.0.9')), isEmpty);
  });

  test('every release from before Quick patch notes has a bundled list', () {
    // The GitHub releases published without a "Quick patch notes" heading.
    const tags = [
      '0.5.0',
      '0.4.0',
      '0.3.0-macos',
      '0.3.0',
      '0.2.1',
      '0.2.0',
      '0.1.1',
      '0.1.0',
    ];
    for (final tag in tags) {
      expect(patchNotesFor(release(tag)), isNotEmpty, reason: tag);
    }
  });

  test('compares versions both ways', () {
    final all = [
      release('0.6.0', notes: '## Quick patch notes\n- Six'),
      release('0.5.0'),
      release('0.4.0'),
      release('0.3.0'),
    ];
    final current = ReleaseVersion.tryParse('0.4.0')!;

    final up = compareReleases(all, current: current, target: all[0]);
    expect(up.newer, isTrue);
    expect(up.steps.map((s) => s.$1.version.toString()), ['0.6.0', '0.5.0']);
    expect(up.steps.first.$2, ['Six']);

    final down = compareReleases(all, current: current, target: all[3]);
    expect(down.newer, isFalse);
    expect(down.steps.map((s) => s.$1.version.toString()), ['0.4.0']);
  });

  test('the installed version has its own list, or the bundled one', () {
    final beta = ReleaseVersion.tryParse('1.0.0-beta.7')!;
    final own = release('1.0.0-beta.7', notes: '## Quick patch notes\n- Seven');
    final found = installedPatchNotes([
      release('1.0.0', notes: '## Quick patch notes\n- Final'),
      own,
    ], beta);
    expect(found.release, own);
    expect(found.notes, ['Seven']);

    // Before the first check, only the bundled lists are known.
    expect(installedPatchNotes(const [], beta).notes, isEmpty);
    expect(
      installedPatchNotes(const [], ReleaseVersion.tryParse('0.5.0')!).notes,
      kBundledPatchNotes['0.5.0'],
    );
  });
}
