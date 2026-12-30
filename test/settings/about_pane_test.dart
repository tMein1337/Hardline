// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/app_info.dart';
import 'package:hardline/features/settings/panes/about_pane.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1400, 1100),
    String? releaseTag,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: Scaffold(body: AboutPane(releaseTag: releaseTag)),
      ),
    );
  }

  testWidgets('copyright and no-warranty notice are a Legal row', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining(kWarrantyNotice), findsNothing);

    await tester.tap(find.byKey(const Key('about_notice')));
    await tester.pump();
    expect(find.textContaining(kWarrantyNotice), findsOneWidget);
    expect(find.textContaining(kCopyright), findsOneWidget);
  });

  testWidgets('a build from a release links that release', (tester) async {
    final opened = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') {
        opened.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final button = find.byKey(const Key('about_open_release'));
    final version = find.textContaining(kLicenseSpdx).first;

    await pump(tester, releaseTag: 'v1.2.3-beta.4');
    expect(
      tester.getRect(button).left,
      greaterThan(tester.getRect(version).right),
    );
    await tester.tap(button);
    await tester.pump();
    expect(opened, ['$kRepositoryUrl/releases/tag/v1.2.3-beta.4']);

    // Without the width for it the button goes under the version.
    await pump(tester, size: const Size(390, 740), releaseTag: 'v1.2.3-beta.4');
    expect(
      tester.getRect(button).top,
      greaterThanOrEqualTo(tester.getRect(version).bottom),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('no release link outside the browser or without a tag', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const Key('about_open_release')), findsNothing);
    await pump(tester, releaseTag: 'unknown');
    expect(find.byKey(const Key('about_open_release')), findsNothing);
  });

  testWidgets('a Legal row selects what the aside shows', (tester) async {
    await pump(tester);
    expect(find.text('PRIVACY INFORMATION'), findsOneWidget);

    await tester.tap(find.byKey(const Key('about_security')));
    await tester.pump();
    expect(find.text('REPORT A SECURITY ISSUE'), findsOneWidget);
    expect(find.byKey(const Key('about_open_security')), findsOneWidget);
  });

  testWidgets('in a small window a row opens its text where it can be seen', (
    tester,
  ) async {
    const size = Size(692, 560);
    await pump(tester, size: size);
    final opened = find.byKey(const Key('about_open_text'));
    expect(opened, findsNothing);
    expect(find.byKey(const Key('about_aside')), findsNothing);

    for (final doc in [
      'notice',
      'license',
      'source',
      'thirdParty',
      'privacy',
      'security',
    ]) {
      final row = find.byKey(Key('about_$doc'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(opened, findsOneWidget, reason: doc);
      final card = tester.getRect(opened);
      final header = tester.getRect(row);
      expect(card.top, greaterThanOrEqualTo(header.bottom), reason: doc);
      expect(card.top - header.bottom, lessThan(12), reason: doc);
      expect(header.top, greaterThanOrEqualTo(-0.01), reason: doc);
      if (header.height + card.height < size.height - 50) {
        expect(card.bottom, lessThanOrEqualTo(size.height), reason: doc);
      }
    }

    await tester.tap(find.byKey(const Key('about_security')));
    await tester.pumpAndSettle();
    expect(opened, findsNothing);
  });

  testWidgets('a row scrolled to the top stays clear of the Esc pill', (
    tester,
  ) async {
    // Too short for the row and its text together.
    await pump(tester, size: const Size(564, 200));
    final row = find.byKey(const Key('about_source'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.getRect(row).top, greaterThanOrEqualTo(48));
    expect(tester.getRect(row).bottom, lessThan(200));
  });

  testWidgets('Read in full opens the bundled text with a find field', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('about_read_full')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document_viewer')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('document_find')),
      'homeserver',
    );
    await tester.pump();
    expect(find.textContaining('found'), findsOneWidget);

    await tester.tap(find.byKey(const Key('document_close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document_viewer')), findsNothing);
  });
}
