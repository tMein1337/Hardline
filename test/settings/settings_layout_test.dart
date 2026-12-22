// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/widgets/settings_layout.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  final theme = buildThemeData(AppPalettes.dark, AppMetrics.standard);

  Widget host(Widget child) => MaterialApp(
    theme: theme,
    home: Scaffold(body: child),
  );

  group('SettingsCard', () {
    // The voice pane puts a SwitchListTile in a card. While the card was a
    // plain coloured Container, ListTile's own assert fired: it paints its
    // background and ink on the nearest Material ancestor, which was above the
    // card and therefore behind its opaque background.
    testWidgets('is a Material, so a ListTile inside it can ink', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          SettingsCard(
            child: SwitchListTile(
              value: true,
              title: const Text('Share system audio'),
              onChanged: (_) {},
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('draws no box: the rows sit on the page', (tester) async {
      await tester.pumpWidget(host(const SettingsCard(child: Text('body'))));

      final material = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(SettingsCard),
              matching: find.byType(Material),
            )
            .first,
      );

      expect(material.type, MaterialType.transparency);
    });
  });

  group('SettingsDetails', () {
    // The long explanation is folded away where somebody lands, and opening
    // it must not flip the switch it sits under.
    testWidgets('opens on "More" without toggling the switch', (tester) async {
      var value = false;
      await tester.pumpWidget(
        host(
          StatefulBuilder(
            builder: (context, setState) => SettingsSwitchTile(
              value: value,
              title: 'Noise gate',
              subtitle: 'Set too high, people stop hearing you.',
              details: 'The long explanation.',
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      );

      expect(find.text('The long explanation.'), findsNothing);
      // The same row as every other fold in the settings.
      expect(find.byType(SettingsMoreHeader), findsOneWidget);

      final switchAt = tester.getTopLeft(find.byType(CompactSwitch));

      await tester.tap(find.text('More'));
      await tester.pump();

      // Unfolding leaves the switch where it was.
      expect(tester.getTopLeft(find.byType(CompactSwitch)), switchAt);

      expect(find.text('The long explanation.'), findsOneWidget);
      expect(value, isFalse);

      await tester.tap(find.text('Show less'));
      await tester.pump();

      expect(find.text('The long explanation.'), findsNothing);
    });
  });
}
