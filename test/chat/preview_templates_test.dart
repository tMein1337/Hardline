// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/link_previews/builtin_templates.dart';
import 'package:hardline/features/chat/link_previews/link_preview.dart';
import 'package:hardline/features/chat/link_previews/link_preview_card.dart';
import 'package:hardline/features/chat/link_previews/link_preview_prefs.dart';
import 'package:hardline/features/chat/link_previews/preview_template_prefs.dart';
import 'package:hardline/features/chat/link_previews/preview_templates.dart';
import 'package:hardline/features/settings/panes/preview_template_settings.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

PreviewTemplate builtIn(String id) =>
    PreviewTemplate.parse(builtInTemplateSources[id]!, id: id, builtIn: true);

String gitea({String name = 'Gitea PR', String path = '/{o}/{r}/pulls/{n}'}) =>
    jsonEncode({
      'hardline_preview': 1,
      'name': name,
      'match': {
        'domains': ['git.example.org'],
        'path': path,
      },
      'fields': {'title': 'og:title'},
      'card': [
        {'title': '{title}'},
      ],
    });

void main() {
  test('every built-in parses', () {
    for (final id in builtInTemplateSources.keys) {
      expect(builtIn(id).name, isNotEmpty, reason: id);
    }
  });

  test('paths fill placeholders, query keys and the host', () {
    final pr = builtIn('github-pull-request');
    final found = pr.match(
      Uri.parse('https://github.com/tMein1337/Hardline/pull/27'),
    );
    expect(found?.params, {
      'owner': 'tMein1337',
      'repo': 'Hardline',
      'number': '27',
      'host': 'github.com',
    });
    expect(pr.match(Uri.parse('https://github.com/a/b/pull/1/files')), isNull);
    expect(pr.match(Uri.parse('https://gitlab.com/a/b/pull/1')), isNull);

    final yt = builtIn('youtube-video');
    expect(
      yt.match(Uri.parse('https://www.youtube.com/watch?v=abc&t=3'))?.params,
      containsPair('id', 'abc'),
    );
    expect(
      yt.match(Uri.parse('https://youtu.be/xyz'))?.params,
      containsPair('id', 'xyz'),
    );
    expect(yt.match(Uri.parse('https://www.youtube.com/watch')), isNull);
  });

  test('the more exact template wins, then imported over built-in', () {
    final general = PreviewTemplate.parse(
      gitea(path: '/{o}/{r}/{kind}/{n}'),
      id: 'general',
    );
    final exact = PreviewTemplate.parse(gitea(), id: 'exact', builtIn: true);
    final url = Uri.parse('https://git.example.org/a/b/pulls/3');
    expect(pickTemplate(url, [general, exact])?.template.id, 'exact');

    final same = PreviewTemplate.parse(gitea(), id: 'mine');
    expect(pickTemplate(url, [exact, same])?.template.id, 'mine');
    // Two imported, just as exact: the higher one.
    final other = PreviewTemplate.parse(gitea(name: 'Other'), id: 'other');
    expect(pickTemplate(url, [other, same])?.template.id, 'other');
    expect(templateConflicts([other, same, exact]), {'other', 'mine'});
    expect(templateConflicts([general, same]), isEmpty);
  });

  test('sources fall back in order and filters cut text', () {
    final pr = builtIn('github-pull-request');
    final url = Uri.parse('https://github.com/o/r/pull/5');
    final params = pr.match(url)!.params;

    final viaServer = pr.render(
      TemplateInputs(
        params: params,
        og: {'og:title': 'Fix it by mara-k · Pull Request #5 · o/r'},
      ),
    )!;
    expect(
      viaServer.blocks.whereType<HeaderBlock>().single.text,
      'o/r · Pull request #5',
    );
    expect(viaServer.blocks.whereType<TitleBlock>().single.text, 'Fix it');
    final row = viaServer.blocks.whereType<RowBlock>().single;
    // Missing values are left out, never guessed.
    expect(row.items.whereType<BadgeBlock>(), isEmpty);
    expect(row.items.whereType<DiffBlock>(), isEmpty);
    expect((row.items.single as TextBlock).text, 'by mara-k');

    final fetched = pr.render(
      TemplateInputs(
        params: params,
        json: {
          'title': 'Fix it properly',
          'state': 'closed',
          'merged': true,
          'additions': 412,
          'deletions': 38,
          'changed_files': 9,
          'user': {'login': 'mara-k'},
        },
      ),
    )!;
    final full = fetched.blocks.whereType<RowBlock>().single.items;
    final badge = full.whereType<BadgeBlock>().single;
    expect(badge.text, 'merged');
    expect(badge.color, TemplateColor.purple);
    final diff = full.whereType<DiffBlock>().single;
    expect([diff.added, diff.removed], ['+412', '−38']);
  });

  test('fetch stays on the template site', () {
    final wiki = builtIn('wikipedia-article');
    final found = wiki.match(
      Uri.parse('https://de.wikipedia.org/wiki/Matrix_(Protokoll)'),
    )!;
    expect(
      wiki.fetchUrl(found).toString(),
      'https://de.wikipedia.org/api/rest_v1/page/summary/Matrix_(Protokoll)',
    );
    final sneaky = PreviewTemplate.parse(
      jsonEncode({
        'hardline_preview': 1,
        'name': 'Sneaky',
        'match': {
          'domains': ['a.com'],
          'path': '/{x}',
        },
        'fetch': 'https://evil.com/{x}',
        'card': [
          {'title': '{x}'},
        ],
      }),
      id: 's',
    );
    expect(
      sneaky.fetchUrl(sneaky.match(Uri.parse('https://a.com/q'))!),
      isNull,
    );
  });

  test('broken files are refused with a reason', () {
    for (final (text, words) in [
      ('nope', 'not valid JSON'),
      ('{}', 'hardline_preview'),
      (
        '{"hardline_preview":1,"name":"x","match":{"domains":[]}}',
        'no domains',
      ),
      (
        '{"hardline_preview":1,"name":"x","match":{"domains":["a.com"]},'
            '"card":[{"script":"alert(1)"}]}',
        'Unknown card block',
      ),
      (
        '{"hardline_preview":1,"name":"x","match":{"domains":["a.com"]},'
            '"fields":{"t":"window.x"},"card":[{"title":"{t}"}]}',
        'Unknown source',
      ),
      (
        '{"hardline_preview":1,"name":"x","match":{"domains":["a.com"]},'
            '"fetch":"http://a.com","card":[{"title":"x"}]}',
        'https',
      ),
      ('{"a":"${'x' * kMaxTemplateBytes}"}', '64 KB'),
    ]) {
      expect(
        () => PreviewTemplate.parse(text, id: 'x'),
        throwsA(
          isA<PreviewTemplateException>().having(
            (e) => e.message,
            'message',
            contains(words),
          ),
        ),
        reason: text.length > 80 ? text.substring(0, 80) : text,
      );
    }
  });

  test('durations and counts', () {
    expect(formatDuration('727'), '12:07');
    expect(formatDuration('PT1H2M3S'), '1:02:03');
    expect(formatDuration('soon'), isNull);
    expect(formatCount('12345'), '12.3k');
    expect(formatCount('999'), '999');
    expect(formatCount('2000000'), '2M');
    expect(fillTemplate('{a} and {b}', {'a': '1'}), isNull);
    expect(fillTemplate('{a|duration}', {'a': '65'}), '1:05');
  });

  group('stored templates', () {
    late ProviderContainer container;
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
    });

    test('import, duplicate, switch, move, delete and reload', () {
      final controller = container.read(previewTemplatesProvider.notifier);
      final imported = controller.import(gitea());
      expect(
        container.read(previewTemplatesProvider).all.first.id,
        imported.id,
      );
      controller.duplicate('youtube-video');
      controller.setEnabled('github-issue', false);
      controller.move(imported.id, 1);

      final reloaded = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(reloaded.dispose);
      final state = reloaded.read(previewTemplatesProvider);
      expect(state.all[1].id, imported.id);
      expect(
        state.all.where((t) => t.name == 'YouTube video copy'),
        hasLength(1),
      );
      expect(state.isEnabled('github-issue'), isFalse);
      expect(state.all.length, builtInTemplateSources.length + 2);

      controller.remove('youtube-video');
      expect(
        container.read(previewTemplatesProvider).all.map((t) => t.id),
        contains('youtube-video'),
      );
      controller.remove(imported.id);
      expect(
        container.read(previewTemplatesProvider).all.map((t) => t.id),
        isNot(contains(imported.id)),
      );
    });
  });

  test('a self-loaded preview fetches JSON for its template', () async {
    SharedPreferences.setMockInitialValues({
      'link_previews_v1': jsonEncode(
        const LinkPreviewPrefs(normalRooms: PreviewSource.loadMyself).toJson(),
      ),
    });
    final shared = await SharedPreferences.getInstance();
    final fetched = <Uri>[];
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(shared),
        clientProvider.overrideWithValue(FakeMatrixClient()),
        linkPreviewHttpProvider.overrideWithValue(
          MockClient((request) async {
            fetched.add(request.url);
            if (request.url.host == 'api.github.com') {
              return http.Response(
                jsonEncode({'title': 'From API', 'state': 'open'}),
                200,
                headers: {'content-type': 'application/json'},
              );
            }
            return http.Response(
              '<meta property="og:title" content="From page by x · PR">',
              200,
              headers: {'content-type': 'text/html'},
            );
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    final preview = await container.read(
      linkPreviewProvider(
        LinkPreviewRequest(
          Uri.parse('https://github.com/o/r/pull/1'),
          encrypted: false,
        ),
      ).future,
    );
    expect(preview?.template, 'GitHub pull request');
    expect(
      preview!.card!.blocks.whereType<TitleBlock>().single.text,
      'From API',
    );
    expect(fetched.map((u) => u.host), ['github.com', 'api.github.com']);
  });

  testWidgets('a templated card and the settings list render', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final pr = builtIn('github-pull-request');
    final url = Uri.parse('https://github.com/o/r/pull/5');
    final card = pr.render(
      TemplateInputs(
        params: pr.match(url)!.params,
        json: {
          'title': 'Squircles',
          'state': 'open',
          'merged': false,
          'additions': 3,
          'deletions': 1,
          'changed_files': 2,
          'user': {'login': 'mara'},
        },
      ),
    )!;
    container.read(previewTemplatesProvider.notifier).import(gitea());
    container.read(previewTemplatesProvider.notifier).import(gitea(name: 'B'));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: true,
          ),
          home: Scaffold(
            body: ListView(
              children: [
                LinkPreviewCard(
                  preview: LinkPreview(url: url).withCard(card, pr.name),
                  onClose: () {},
                ),
                const PreviewTemplateSettings(),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('Squircles'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('+3'), findsOneWidget);
    expect(find.text('by mara'), findsOneWidget);
    expect(find.text('Conflict'), findsNWidgets(2));
    expect(find.byKey(const Key('preview_templates_docs')), findsOneWidget);

    await tester.tap(find.byKey(const Key('preview_template_github-issue')));
    await tester.pump();
    expect(
      container.read(previewTemplatesProvider).isEnabled('github-issue'),
      isFalse,
    );
  });

  group('docs/preview-templates.md', () {
    final doc = File('docs/preview-templates.md').readAsStringSync();

    test('every example is a valid template', () {
      final examples = RegExp(
        r'```json\n(.*?)```',
        dotAll: true,
      ).allMatches(doc).map((m) => m[1]!).toList();
      expect(examples, isNotEmpty);
      for (final (index, example) in examples.indexed) {
        final template = PreviewTemplate.parse(example, id: 'doc-$index');
        expect(template.card, isNotEmpty);
      }
    });

    test('names every block, colour and icon', () {
      for (final name in [
        for (final c in TemplateColor.values) c.name,
        ...templateIcons,
        for (final block in [
          'header',
          'title',
          'text',
          'row',
          'badge',
          'diff',
          'stat',
          'thumbnail',
        ])
          '"$block"',
      ]) {
        expect(doc, contains(name), reason: name);
      }
    });
  });
}
