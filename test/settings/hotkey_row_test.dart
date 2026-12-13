// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/hotkeys/hotkey.dart';
import 'package:hardline/features/settings/widgets/hotkey_row.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  const bound = Hotkey(modifiers: 0x0003, key: 0x76);

  Future<List<Hotkey>> pump(
    WidgetTester tester, {
    required bool floating,
  }) async {
    final changes = <Hotkey>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(
          AppPalettes.dark,
          AppMetrics.standard,
          floating: floating,
        ),
        home: Scaffold(
          body: HotkeyRow(
            label: 'Mute or unmute yourself',
            hotkey: bound,
            onChanged: changes.add,
          ),
        ),
      ),
    );
    return changes;
  }

  testWidgets('floating: Esc while recording clears the chord', (tester) async {
    final changes = await pump(tester, floating: true);
    expect(find.byTooltip('Unbind'), findsNothing);

    await tester.tap(find.byType(OutlinedButton));
    await tester.pump();
    expect(find.text('Press a chord…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(changes, [const Hotkey.none()]);
  });

  testWidgets('legacy: Esc only stops recording', (tester) async {
    final changes = await pump(tester, floating: false);
    expect(find.byTooltip('Unbind'), findsOneWidget);

    await tester.tap(find.byType(OutlinedButton));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(changes, isEmpty);
    expect(find.text('Press a chord…'), findsNothing);
  });
}
