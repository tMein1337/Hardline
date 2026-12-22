// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/widgets/link_menu.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> openMenu(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showLinkMenu(
                  context,
                  ref,
                  Uri.parse('https://example.org/a'),
                  const Offset(50, 50),
                ),
                child: const Text('chat'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('chat'));
    await tester.pumpAndSettle();
  }

  // The menu closes itself; closing it once more took the page behind it.
  testWidgets('copying a link closes the menu and nothing else', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await openMenu(tester);
    await tester.tap(find.byKey(const Key('link_menu_copy')));
    await tester.pumpAndSettle();

    expect(copied, 'https://example.org/a');
    expect(find.byKey(const Key('link_menu_copy')), findsNothing);
    expect(find.text('chat'), findsOneWidget);
  });

  testWidgets('allowing a site leaves the page open', (tester) async {
    await openMenu(tester);
    await tester.tap(find.byKey(const Key('link_menu_allow_site')));
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsOneWidget);

    await tester.tap(find.text('chat'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link_menu_block_site')), findsOneWidget);
  });
}
