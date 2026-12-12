// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/link_previews/link_preview_prefs.dart';
import 'package:hardline/features/chat/link_previews/site_groups.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<ProviderContainer> container() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('site group files', () {
    test('round-trip name and lists, never the built-in flag', () {
      final file = siteGroupFile(builtInSiteGroups.first);
      final group = parseSiteGroupFile(file, id: 'x');
      expect(group.id, 'x');
      expect(group.builtIn, isFalse);
      expect(group.name, builtInSiteGroups.first.name);
      expect(group.block, builtInSiteGroups.first.block);
    });

    test('refuse what is not a group', () {
      for (final source in [
        'nope',
        '{"name": "x"}',
        '{"format": "hardline-site-group", "version": 2, "allow": ["a.org"]}',
        '{"format": "hardline-site-group", "version": 1}',
      ]) {
        expect(
          () => parseSiteGroupFile(source, id: 'x'),
          throwsA(isA<SiteGroupFileException>()),
          reason: source,
        );
      }
    });
  });

  group('LinkPreviewPrefsController', () {
    test('imports a group to the top and removes it again', () async {
      final c = await container();
      final controller = c.read(linkPreviewPrefsProvider.notifier);
      final group = controller.importGroup(
        '{"format": "hardline-site-group", "version": 1, '
        '"name": "Friends", "allow": ["Friend.example"]}',
      );
      final groups = c.read(linkPreviewPrefsProvider).groups;
      expect(groups.first.id, group.id);
      expect(groups.first.allow, ['friend.example']);

      controller.removeGroup(group.id);
      expect(c.read(linkPreviewPrefsProvider).groups, builtInSiteGroups);

      controller.removeGroup(builtInSiteGroups.first.id);
      expect(c.read(linkPreviewPrefsProvider).groups, builtInSiteGroups);
    });

    test('adding a site makes "My sites" on top, which then decides', () async {
      final c = await container();
      final controller = c.read(linkPreviewPrefsProvider.notifier);
      controller.addSite('Example.org', allow: true);
      var prefs = c.read(linkPreviewPrefsProvider);
      expect(prefs.groups.first.id, kMySitesId);
      expect(
        decideSite(
          'www.example.org',
          prefs.groups,
          allowUnlisted: false,
        ).allowed,
        isTrue,
      );

      controller.addSite('example.org', allow: false);
      prefs = c.read(linkPreviewPrefsProvider);
      expect(prefs.groups.where((g) => g.id == kMySitesId), hasLength(1));
      expect(prefs.groups.first.allow, isEmpty);
      expect(prefs.groups.first.block, ['example.org']);
      expect(
        decideSite('example.org', prefs.groups, allowUnlisted: true).allowed,
        isFalse,
      );
    });
  });
}
