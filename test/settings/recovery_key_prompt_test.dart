// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/encryption/recovery_key_prompt.dart';

import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  /// Opens the prompt and returns what it will hand back, once closed.
  Future<List<String?>> open(
    WidgetTester tester, {
    bool floating = true,
  }) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final results = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(
          AppPalettes.dark,
          AppMetrics.standard,
          floating: floating,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                await promptForRecoveryKey(context, title: 'Recovery key'),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return results;
  }

  for (final floating in [true, false]) {
    testWidgets('the key is typed into boxes (floating: $floating)', (
      tester,
    ) async {
      final results = await open(tester, floating: floating);
      expect(find.byKey(const Key('recovery_key_prompt')), findsOneWidget);

      await tester.tap(find.byKey(const Key('recovery_key_confirm')));
      await tester.pumpAndSettle();
      expect(results, isEmpty, reason: 'nothing typed yet');

      await tester.enterText(
        find.byKey(const Key('recovery_key_input')),
        'EsT1 2Abc-3def g',
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('recovery_key_group_1')),
          matching: find.text('A'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('recovery_key_confirm')));
      await tester.pumpAndSettle();
      expect(results, ['EsT1 2Abc 3def g']);
    });
  }

  testWidgets('a passphrase goes in a plain field instead', (tester) async {
    final results = await open(tester);
    await tester.tap(find.byKey(const Key('recovery_key_kind')));
    await tester.pump();
    expect(find.byKey(const Key('recovery_key_input')), findsNothing);

    await tester.enterText(
      find.byKey(const Key('recovery_key_passphrase')),
      ' correct horse ',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('recovery_key_confirm')));
    await tester.pumpAndSettle();
    expect(results, ['correct horse']);
  });

  testWidgets('cancelling returns nothing', (tester) async {
    final results = await open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(results, [null]);
  });

  group('pasting', () {
    const key = 'EsTc abcd efgh ijkl mnop qrst uvwx yzAB CDEF GHIJ KLMN OPQR';

    void clipboard(WidgetTester tester, String text) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => {'text': text},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
    }

    Future<void> confirm(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('recovery_key_confirm')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Ctrl+V fills the boxes',
      (tester) async {
        clipboard(tester, '  $key\n');
        final results = await open(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        await confirm(tester);
        expect(results, [key]);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.linux,
      }),
    );

    testWidgets(
      'Cmd+V fills the boxes on macOS',
      (tester) async {
        clipboard(tester, key);
        final results = await open(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
        await confirm(tester);
        expect(results, [key]);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets('right-click offers to paste', (tester) async {
      clipboard(tester, key);
      final results = await open(tester);
      await tester.tap(
        // The middle of a group is the gap between two boxes: the click
        // has to reach the field there too.
        find.byKey(const Key('recovery_key_group_0')),
        buttons: kSecondaryButton,
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recovery_key_paste')));
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(results, [key]);
    });

    testWidgets('a whole key replaces what was typed, a part is added', (
      tester,
    ) async {
      final results = await open(tester);
      await tester.enterText(
        find.byKey(const Key('recovery_key_input')),
        'XXXX',
      );
      clipboard(tester, key);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(results, [key]);

      final more = await open(tester);
      await tester.enterText(
        find.byKey(const Key('recovery_key_input')),
        'EsTc',
      );
      clipboard(tester, 'abcd efgh');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(more, ['EsTc abcd efgh']);
    });
  });
}
