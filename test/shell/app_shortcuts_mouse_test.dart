// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/hotkeys/hotkey.dart';
import 'package:hardline/features/search/search_prefs.dart';
import 'package:hardline/features/shell/app_shortcuts.dart';
import 'package:hardline/features/voice/push_to_talk.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

/// The app's own chords on mouse buttons: seen by [AppShortcuts] wherever the
/// pointer is. The shortcuts overview stands in for all of them.
void main() {
  Future<void> pump(WidgetTester tester, {int modifiers = 0}) async {
    SharedPreferences.setMockInitialValues({
      'app_hotkeys_v1': jsonEncode({
        AppHotkey.shortcuts.name: Hotkey(
          modifiers: modifiers,
          key: PushToTalkMouse.back,
        ).toJson(),
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(FakeMatrixClient()),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const AppShortcuts(child: SizedBox.expand()),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> press(
    WidgetTester tester,
    int buttons, {
    Offset at = const Offset(50, 50),
  }) async {
    final gesture = await tester.startGesture(
      at,
      kind: PointerDeviceKind.mouse,
      buttons: buttons,
    );
    await gesture.up();
    await tester.pumpAndSettle();
  }

  final overview = find.byKey(const Key('shortcuts_overview'));

  testWidgets('a bound button runs its action, others do not', (tester) async {
    await pump(tester);
    await press(tester, kPrimaryMouseButton);
    await press(tester, kForwardMouseButton);
    expect(overview, findsNothing);

    await press(tester, kBackMouseButton);
    expect(overview, findsOneWidget);
    expect(
      find.descendant(of: overview, matching: find.text('Mouse button 4')),
      findsOneWidget,
    );

    // With something open on top the shell's chords rest, as they do for keys.
    // On the card: any button on the barrier around it closes it.
    await press(tester, kBackMouseButton, at: tester.getCenter(overview));
    expect(overview, findsOneWidget);
  });

  testWidgets('counts while another button is already down', (tester) async {
    await pump(tester);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    const at = Offset(50, 50);
    await tester.sendEventToBinding(mouse.down(at));
    await tester.sendEventToBinding(
      mouse.move(at, buttons: kPrimaryMouseButton | kBackMouseButton),
    );
    await tester.sendEventToBinding(mouse.up());
    await tester.pumpAndSettle();
    expect(overview, findsOneWidget);
  });

  testWidgets('turning the wheel meanwhile is not another press', (
    tester,
  ) async {
    await pump(tester);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    const at = Offset(50, 50);
    await tester.sendEventToBinding(mouse.down(at, buttons: kBackMouseButton));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(overview)).pop();
    await tester.pumpAndSettle();
    expect(overview, findsNothing);

    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 20)));
    await tester.sendEventToBinding(
      mouse.move(at + const Offset(5, 5), buttons: kBackMouseButton),
    );
    await tester.pumpAndSettle();
    expect(overview, findsNothing);
    await tester.sendEventToBinding(mouse.up());
  });

  testWidgets('a modifier in the chord has to be held', (tester) async {
    await pump(tester, modifiers: HotkeyModifier.control);
    await press(tester, kBackMouseButton);
    expect(overview, findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await press(tester, kBackMouseButton);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(overview, findsOneWidget);
  });
}
