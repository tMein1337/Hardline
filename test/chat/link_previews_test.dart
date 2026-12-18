// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/link_previews/link_preview.dart';
import 'package:hardline/features/chat/link_previews/link_preview_card.dart';
import 'package:hardline/features/chat/link_previews/link_preview_prefs.dart';
import 'package:hardline/features/chat/link_previews/site_groups.dart';
import 'package:hardline/features/settings/panes/link_preview_settings.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

void main() {
  test('a domain matches itself and its subdomains only', () {
    expect(matchesDomain('github.com', 'github.com'), isTrue);
    expect(matchesDomain('Gist.GitHub.com', 'github.com'), isTrue);
    expect(matchesDomain('notgithub.com', 'github.com'), isFalse);
    expect(matchesDomain('github.com.evil.io', 'github.com'), isFalse);
  });

  // The fully qualified spelling is the same site, and must not slip past a
  // block list.
  test('a trailing dot does not change the domain', () {
    expect(matchesDomain('grabify.link.', 'grabify.link'), isTrue);
    expect(matchesDomain('x.grabify.link.', 'grabify.link'), isTrue);
    expect(matchesDomain('grabify.link', 'grabify.link.'), isTrue);
    expect(
      decideSite('grabify.link.', const [
        SiteGroup(id: 'b', name: 'B', block: ['grabify.link']),
      ], allowUnlisted: true).allowed,
      isFalse,
    );
  });

  test('the first enabled group that names a site decides', () {
    const groups = [
      SiteGroup(id: 'off', name: 'Off', allow: ['a.com'], enabled: false),
      SiteGroup(id: 'block', name: 'Block', block: ['bad.a.com']),
      SiteGroup(id: 'allow', name: 'Allow', allow: ['a.com']),
      SiteGroup(
        id: 'mixed',
        name: 'Mixed',
        allow: ['b.com'],
        block: ['x.b.com'],
      ),
    ];
    expect(decideSite('bad.a.com', groups, allowUnlisted: true).allowed, false);
    final a = decideSite('www.a.com', groups, allowUnlisted: false);
    expect(a.allowed, isTrue);
    expect(a.group?.id, 'allow');
    // Inside a group a block wins.
    expect(decideSite('x.b.com', groups, allowUnlisted: true).allowed, false);
    expect(groups[3].kind, SiteGroupKind.mixed);
    final unlisted = decideSite('c.com', groups, allowUnlisted: false);
    expect(unlisted.allowed, isFalse);
    expect(unlisted.group, isNull);
    expect(decideSite('c.com', groups, allowUnlisted: true).allowed, isTrue);
  });

  test('built-ins block trackers and shorteners, social is off', () {
    final groups = builtInSiteGroups;
    expect(groups.every((g) => g.builtIn), isTrue);
    expect(decideSite('bit.ly', groups, allowUnlisted: true).allowed, false);
    expect(
      decideSite('grabify.link', groups, allowUnlisted: true).allowed,
      false,
    );
    expect(
      decideSite('github.com', groups, allowUnlisted: false).allowed,
      isTrue,
    );
    expect(
      decideSite('reddit.com', groups, allowUnlisted: false).allowed,
      isFalse,
    );
  });

  test('settings round-trip; built-ins keep their content', () {
    final prefs = const LinkPreviewPrefs().copyWith(
      normalRooms: PreviewSource.loadMyself,
      encryptedRooms: PreviewSource.homeserver,
      fallback: true,
      allowUnlisted: true,
      hidden: {r'$e1'},
      groups: [
        const SiteGroup(id: 'mine', name: 'Mine', allow: ['example.org']),
        builtInSiteGroups.last.copyWith(enabled: true),
        builtInSiteGroups.first,
      ],
    );
    final back = LinkPreviewPrefs.fromJson(
      jsonDecode(jsonEncode(prefs.toJson())),
    );
    expect(back.normalRooms, PreviewSource.loadMyself);
    expect(back.encryptedRooms, PreviewSource.homeserver);
    expect(back.fallback, isTrue);
    expect(back.allowUnlisted, isTrue);
    expect(back.hidden, {r'$e1'});
    expect(back.groups.take(3).map((g) => g.id), [
      'mine',
      builtInSiteGroups.last.id,
      builtInSiteGroups.first.id,
    ]);
    expect(back.groups[1].enabled, isTrue);
    expect(back.groups[1].allow, builtInSiteGroups.last.allow);
    // Built-ins that were not saved come last, all of them once.
    expect(back.groups.length, builtInSiteGroups.length + 1);
    expect(back.groups.map((g) => g.id).toSet().length, back.groups.length);
  });

  test('junk settings fall back to the defaults', () {
    final junk = LinkPreviewPrefs.fromJson({
      'normal': 'telepathy',
      'groups': [
        {
          'id': 'code',
          'name': 'Fake code',
          'allow': ['evil.com'],
        },
        'nope',
      ],
    });
    expect(junk.normalRooms, PreviewSource.homeserver);
    expect(junk.encryptedRooms, PreviewSource.off);
    // A saved group cannot take a built-in's id.
    expect(junk.groups.firstWhere((g) => g.id == 'code').builtIn, isTrue);
    expect(junk.groups.length, builtInSiteGroups.length);
  });

  test('reads Open Graph with title and description as fallbacks', () {
    final og = readOpenGraph('''
<html><head>
<title>Page title</title>
<meta property="og:title" content="OG title">
<meta name="description" content="Plain description">
<meta property="OG:Image" content="/img.png">
</head></html>''');
    expect(og['og:title'], 'OG title');
    expect(og['og:description'], 'Plain description');
    final preview = LinkPreview.fromOpenGraph(
      Uri.parse('https://example.org/a/b'),
      og,
    );
    expect(preview.image, Uri.parse('https://example.org/img.png'));
    expect(preview.siteName, 'example.org');

    final plain = LinkPreview.fromOpenGraph(Uri.parse('https://example.org'), {
      'og:image': 'http://insecure/x.png',
      'og:title': '  a \n b ',
    });
    expect(plain.image, isNull);
    expect(plain.title, 'a b');
  });

  test('previewable links skip matrix.to and repeats', () {
    final links = previewableLinks(
      'see https://a.com/x and https://matrix.to/#/@a:b '
      'and https://a.com/x again, then http://b.org',
    );
    expect(links, [Uri.parse('https://a.com/x'), Uri.parse('http://b.org')]);
  });

  group('self-loaded previews', () {
    late List<Uri> fetched;

    Future<ProviderContainer> container(
      LinkPreviewPrefs prefs, {
      http.Response Function(http.Request request)? answer,
    }) async {
      SharedPreferences.setMockInitialValues({
        'link_previews_v1': jsonEncode(prefs.toJson()),
      });
      final shared = await SharedPreferences.getInstance();
      fetched = [];
      final c = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(shared),
          clientProvider.overrideWithValue(FakeMatrixClient()),
          linkPreviewHttpProvider.overrideWithValue(
            MockClient((request) async {
              fetched.add(request.url);
              if (answer != null) return answer(request);
              return http.Response(
                '<title>Repo</title>'
                '<meta property="og:description" content="Code">',
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('load allowed https sites only', () async {
      final c = await container(
        const LinkPreviewPrefs(normalRooms: PreviewSource.loadMyself),
      );
      final ok = await c.read(
        linkPreviewProvider(
          LinkPreviewRequest(
            Uri.parse('https://github.com/x'),
            encrypted: false,
          ),
        ).future,
      );
      expect(ok?.title, 'Repo');
      expect(ok?.selfLoaded, isTrue);

      for (final url in [
        'https://unlisted.example/x',
        'https://bit.ly/abc',
        'http://github.com/x',
      ]) {
        final none = await c.read(
          linkPreviewProvider(
            LinkPreviewRequest(Uri.parse(url), encrypted: false),
          ).future,
        );
        expect(none, isNull, reason: url);
      }
      expect(fetched, [Uri.parse('https://github.com/x')]);
    });

    // Closing one preview used to rebuild every preview provider, which in
    // this mode means contacting every site again.
    test('closing a preview does not load the others again', () async {
      final c = await container(
        const LinkPreviewPrefs(normalRooms: PreviewSource.loadMyself),
      );
      final request = linkPreviewProvider(
        LinkPreviewRequest(Uri.parse('https://github.com/x'), encrypted: false),
      );
      expect((await c.read(request.future))?.title, 'Repo');

      c.read(linkPreviewPrefsProvider.notifier).hide(r'$other');
      expect((await c.read(request.future))?.title, 'Repo');
      expect(fetched, [Uri.parse('https://github.com/x')]);

      // A setting that does matter still reloads.
      c
          .read(linkPreviewPrefsProvider.notifier)
          .update((p) => p.copyWith(allowUnlisted: true));
      await c.read(request.future);
      expect(fetched, hasLength(2));
    });

    test('redirects are followed only to allowed sites', () async {
      final c = await container(
        const LinkPreviewPrefs(normalRooms: PreviewSource.loadMyself),
        answer: (request) => switch (request.url.path) {
          '/away' => http.Response(
            '',
            302,
            headers: {'location': 'https://unlisted.example/track'},
          ),
          '/moved' => http.Response('', 301, headers: {'location': '/x'}),
          _ => http.Response(
            '<title>Repo</title>',
            200,
            headers: {'content-type': 'text/html'},
          ),
        },
      );
      Future<LinkPreview?> load(String url) => c.read(
        linkPreviewProvider(
          LinkPreviewRequest(Uri.parse(url), encrypted: false),
        ).future,
      );

      expect(await load('https://github.com/away'), isNull);
      expect(fetched, [Uri.parse('https://github.com/away')]);

      fetched.clear();
      expect((await load('https://github.com/moved'))?.title, 'Repo');
      expect(fetched, [
        Uri.parse('https://github.com/moved'),
        Uri.parse('https://github.com/x'),
      ]);
    });

    test('preview pictures come only from allowed sites', () async {
      final c = await container(
        const LinkPreviewPrefs(normalRooms: PreviewSource.loadMyself),
        answer: (request) => http.Response.bytes(
          [1, 2, 3],
          200,
          headers: {'content-type': 'image/png'},
        ),
      );
      Future<List<int>?> picture(String url) =>
          c.read(previewImageProvider(Uri.parse(url)).future);

      expect(await picture('https://cdn.unlisted.example/a.png'), isNull);
      expect(await picture('https://grabify.link/a.png'), isNull);
      expect(fetched, isEmpty);
      expect(await picture('https://github.com/a.png'), [1, 2, 3]);
    });

    test('encrypted rooms are off by default', () async {
      final c = await container(
        const LinkPreviewPrefs(normalRooms: PreviewSource.loadMyself),
      );
      final none = await c.read(
        linkPreviewProvider(
          LinkPreviewRequest(
            Uri.parse('https://github.com/x'),
            encrypted: true,
          ),
        ).future,
      );
      expect(none, isNull);
      expect(fetched, isEmpty);
    });
  });

  testWidgets('settings switch and move groups', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: true,
          ),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  LinkPreviewSettings(),
                  LinkPreviewSettings(sites: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('link_previews_fallback')), findsOneWidget);

    await tester.tap(find.byKey(const Key('site_group_code')));
    await tester.pump();
    final groups = container.read(linkPreviewPrefsProvider).groups;
    expect(groups.firstWhere((g) => g.id == 'code').enabled, isFalse);
    expect(prefs.getString('link_previews_v1'), contains('"code"'));

    container.read(linkPreviewPrefsProvider.notifier).moveGroup('code', -1);
    expect(
      container
          .read(linkPreviewPrefsProvider)
          .groups
          .indexWhere((g) => g.id == 'code'),
      builtInSiteGroups.indexWhere((g) => g.id == 'code') - 1,
    );
    container.read(linkPreviewPrefsProvider.notifier).hide(r'$e');
    expect(container.read(linkPreviewPrefsProvider).hidden, {r'$e'});
  });
}
