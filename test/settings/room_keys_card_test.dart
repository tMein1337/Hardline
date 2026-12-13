// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/encryption/room_keys_card.dart';
import 'package:hardline/features/settings/widgets/text_prompt.dart';

import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

Widget _app(Widget child, {bool floating = true}) => ProviderScope(
  child: MaterialApp(
    theme: buildThemeData(
      AppPalettes.dark,
      AppMetrics.standard,
      floating: floating,
    ),
    home: Scaffold(
      body: Center(child: SizedBox(width: 420, child: child)),
    ),
  ),
);

void main() {
  for (final floating in [true, false]) {
    testWidgets('offers export and import (floating: $floating)', (
      tester,
    ) async {
      await tester.pumpWidget(_app(const RoomKeysCard(), floating: floating));
      expect(find.text('Room keys'), findsOneWidget);
      expect(find.byKey(const Key('room_keys_export')), findsOneWidget);
      expect(find.byKey(const Key('room_keys_import')), findsOneWidget);
    });
  }

  testWidgets('export asks for a passphrase twice, and cancel does nothing', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const RoomKeysCard()));
    await tester.tap(find.byKey(const Key('room_keys_export')));
    await tester.pumpAndSettle();

    expect(find.text('Export room keys'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Export room keys'), findsNothing);
    // Back to idle: both buttons still enabled.
    final export = tester.widget<OutlinedButton>(
      find.byKey(const Key('room_keys_export')),
    );
    expect(export.onPressed, isNotNull);
  });

  testWidgets('a passphrase prompt keeps spaces at either end', (tester) async {
    final results = <String?>[];
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Column(
            children: [
              TextButton(
                onPressed: () async => results.add(
                  await promptForText(
                    context,
                    title: 'kept',
                    obscure: true,
                    trim: false,
                  ),
                ),
                child: const Text('kept'),
              ),
              TextButton(
                onPressed: () async =>
                    results.add(await promptForText(context, title: 'trimmed')),
                child: const Text('trimmed'),
              ),
            ],
          ),
        ),
      ),
    );

    for (final label in ['kept', 'trimmed']) {
      await tester.tap(find.widgetWithText(TextButton, label));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), ' pass phrase ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }
    expect(results, [' pass phrase ', 'pass phrase']);
  });
}
