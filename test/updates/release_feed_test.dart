// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/updates/release_feed.dart';
import 'package:hardline/features/updates/release_version.dart';

ReleaseVersion v(String s) => ReleaseVersion.tryParse(s)!;

Map<String, Object?> releaseJson(
  String tag, {
  bool prerelease = false,
  bool draft = false,
  List<String> assets = const [],
}) => {
  'tag_name': tag,
  'html_url': 'https://github.com/tMein1337/Hardline/releases/tag/$tag',
  'prerelease': prerelease,
  'draft': draft,
  'name': 'Hardline ${tag.substring(1)}',
  'body': 'Notes',
  'published_at': '2026-11-26T20:09:00Z',
  'assets': [
    for (final name in assets)
      {
        'name': name,
        'size': 10,
        'browser_download_url':
            'https://github.com/tMein1337/Hardline/releases/download/$tag/$name',
      },
  ],
};

void main() {
  group('ReleaseVersion', () {
    test('parses tags with and without v, ignores build metadata', () {
      expect(v('v0.4.0'), v('0.4.0+7'));
      expect(v('0.5.0-beta.1').preRelease, ['beta', '1']);
      expect(ReleaseVersion.tryParse('nightly'), isNull);
      expect(ReleaseVersion.tryParse('v0.4'), isNull);
      expect(ReleaseVersion.tryParse('v01.0.0'), isNull);
    });

    test('orders by SemVer precedence', () {
      final ordered = [
        '0.3.1',
        '0.4.0-alpha',
        '0.4.0-alpha.1',
        '0.4.0-alpha.beta',
        '0.4.0-beta',
        '0.4.0-beta.2',
        '0.4.0-beta.11',
        '0.4.0-rc.1',
        '0.4.0',
        '0.4.1',
        '0.10.0',
        '1.0.0',
      ].map(v).toList();
      for (var i = 0; i < ordered.length - 1; i++) {
        expect(
          ordered[i + 1] > ordered[i],
          isTrue,
          reason: '${ordered[i + 1]} > ${ordered[i]}',
        );
        expect(ordered[i] > ordered[i + 1], isFalse);
      }
    });
  });

  group('parseReleases', () {
    test('skips drafts, non-version tags and foreign download URLs', () {
      final json = [
        releaseJson('v0.5.0', draft: true),
        releaseJson('vNext'),
        releaseJson('v0.4.0', assets: ['SHA256SUMS.txt']),
        {
          ...releaseJson('v0.3.0'),
          'assets': [
            {
              'name': 'evil.exe',
              'browser_download_url': 'https://example.com/evil.exe',
            },
          ],
        },
        'garbage',
      ];
      final releases = parseReleases(json);
      expect(releases.map((r) => r.tag), ['v0.4.0', 'v0.3.0']);
      expect(releases.first.asset('SHA256SUMS.txt'), isNotNull);
      expect(releases.last.assets, isEmpty);
      expect(parseReleases({'message': 'rate limited'}), isEmpty);
    });

    test('treats a SemVer pre-release tag as a pre-release', () {
      final release = parseReleases([releaseJson('v0.5.0-rc.1')]).single;
      expect(release.preRelease, isTrue);
    });

    test('names the platform assets like the packaging scripts do', () {
      final release = parseReleases([releaseJson('v0.5.0')]).single;
      expect(release.windowsSetupName, 'hardline-0.5.0-windows-setup.exe');
      expect(release.macosImageName, 'hardline-0.5.0-macos.dmg');
    });
  });

  group('newestUpdate', () {
    final releases = parseReleases([
      releaseJson('v0.6.0-beta.1', prerelease: true),
      releaseJson('v0.5.0'),
      releaseJson('v0.4.0'),
    ]);

    test('stable ignores pre-releases', () {
      final update = newestUpdate(
        releases,
        current: v('0.4.0'),
        channel: UpdateChannel.stable,
      );
      expect(update?.tag, 'v0.5.0');
    });

    test('pre-release channel offers the newest of both', () {
      final update = newestUpdate(
        releases,
        current: v('0.4.0'),
        channel: UpdateChannel.preRelease,
      );
      expect(update?.tag, 'v0.6.0-beta.1');
    });

    test('nothing when the running build is newest', () {
      expect(
        newestUpdate(
          releases,
          current: v('0.5.0'),
          channel: UpdateChannel.stable,
        ),
        isNull,
      );
      // A pre-release user is not "downgraded" to the stable it precedes.
      expect(
        newestUpdate(
          releases,
          current: v('0.6.0-beta.1'),
          channel: UpdateChannel.stable,
        ),
        isNull,
      );
    });
  });

  test('parseChecksums reads the combined sums file', () {
    final sums = parseChecksums(
      '52E6DC5140B39207C6BD0D348D2487B2FDB9CE3F7EC02E303AFAF2A666A0F81F  '
      'hardline-0.4.0-windows-setup.exe\r\n'
      'f3e000f3d38d75b00e2bc8f13f9d0a3530b6f9c516c234ff20a1683d806678a3 '
      '*hardline-0.4.0-macos.dmg\n'
      'not a line\n',
    );
    expect(sums, {
      'hardline-0.4.0-windows-setup.exe':
          '52e6dc5140b39207c6bd0d348d2487b2fdb9ce3f7ec02e303afaf2a666a0f81f',
      'hardline-0.4.0-macos.dmg':
          'f3e000f3d38d75b00e2bc8f13f9d0a3530b6f9c516c234ff20a1683d806678a3',
    });
  });
}
