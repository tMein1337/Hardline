// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/panes/keyword_settings.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

import '../support/fake_matrix.dart';

void main() {
  late FakeMatrixClient client;

  Future<void> pump(WidgetTester tester, {bool floating = true}) async {
    client = FakeMatrixClient();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [clientProvider.overrideWithValue(client)],
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: floating,
          ),
          home: const Scaffold(body: KeywordSettings()),
        ),
      ),
    );
  }

  for (final floating in [true, false]) {
    testWidgets('keywords are added, paused and removed '
        '(${floating ? 'floating' : 'legacy'})', (tester) async {
      await pump(tester, floating: floating);

      await tester.enterText(find.byKey(const Key('keyword_field')), 'deploy');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('keyword_deploy')), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );

      // Twice is said, not sent.
      await tester.enterText(find.byKey(const Key('keyword_field')), 'Deploy');
      await tester.tap(find.byKey(const Key('keyword_add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('keyword_error')), findsOneWidget);

      await tester.tap(find.byKey(const Key('keyword_toggle_deploy')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('keyword_remove_deploy')));
      await tester.pumpAndSettle();
      // The sync tick that carries the change is debounced.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('keyword_deploy')), findsNothing);
      expect(client.calls, [
        'pushrule set content deploy',
        'pushrule disable content deploy',
        'pushrule delete content deploy',
      ]);
    });
  }
}
