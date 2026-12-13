// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/app_info.dart';
import 'package:hardline/features/settings/panes/about_pane.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  Future<void> pump(WidgetTester tester, {bool floating = true}) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(
          AppPalettes.dark,
          AppMetrics.standard,
          floating: floating,
        ),
        home: const Scaffold(body: AboutPane()),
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

  testWidgets('a Legal row selects what the aside shows', (tester) async {
    await pump(tester);
    expect(find.text('PRIVACY INFORMATION'), findsOneWidget);

    await tester.tap(find.byKey(const Key('about_security')));
    await tester.pump();
    expect(find.text('REPORT A SECURITY ISSUE'), findsOneWidget);
    expect(find.byKey(const Key('about_open_security')), findsOneWidget);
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

  testWidgets('legacy keeps its own page', (tester) async {
    await pump(tester, floating: false);
    expect(find.text('Independence'.toUpperCase()), findsOneWidget);
    expect(find.byKey(const Key('about_security')), findsNothing);
  });
}
