// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/panes/call_view_settings.dart';
import 'package:hardline/features/voice/call_view_prefs.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() => setL10nLocale(const Locale('en')));

  Future<ProviderContainer> show(
    WidgetTester tester, {
    double width = 632,
    double textScale = 1,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(1200, 1600),
              textScaler: TextScaler.linear(textScale),
            ),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: const SingleChildScrollView(
                    child: InCallMoreSettings(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return container;
  }

  testWidgets('a click on a tile picks its layout', (tester) async {
    final semantics = tester.ensureSemantics();
    final container = await show(tester);
    for (final layout in [CallLayout.focus, CallLayout.grid, CallLayout.auto]) {
      await tester.tap(find.byKey(Key('call_layout_${layout.name}')));
      await tester.pumpAndSettle();
      expect(container.read(callViewPrefsProvider).layout, layout);
      for (final other in CallLayout.values) {
        expect(
          tester.getSemantics(find.byKey(Key('call_layout_${other.name}'))),
          isSemantics(isSelected: other == layout, isButton: true),
        );
      }
    }
    semantics.dispose();
  });

  testWidgets('the tiles stay equally tall where their text wraps', (
    tester,
  ) async {
    setL10nLocale(const Locale('de'));
    await show(tester, width: 420, textScale: 1.5);
    expect(tester.takeException(), isNull);
    final heights = {
      for (final layout in CallLayout.values)
        tester.getSize(find.byKey(Key('call_layout_${layout.name}'))).height,
    };
    expect(heights, hasLength(1));
  });
}
