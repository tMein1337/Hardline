// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/panes/account_extras.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  test('client secrets are long and differ', () {
    final a = newClientSecret(Random(1));
    final b = newClientSecret(Random(2));
    expect(a, hasLength(32));
    expect(a, isNot(b));
    expect(RegExp(r'^[A-Za-z0-9]+$').hasMatch(a), isTrue);
  });

  testWidgets('deactivating needs the box ticked and returns erase', (
    tester,
  ) async {
    bool? result = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<bool>(
              context: context,
              builder: (_) => const DeactivateDialog(),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final confirm = find.byKey(const Key('deactivate_confirm'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tester.tap(find.byKey(const Key('deactivate_erase')));
    await tester.tap(find.byKey(const Key('deactivate_understood')));
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}
