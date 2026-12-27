// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/hotkeys/hotkey.dart';
import 'package:hardline/features/settings/widgets/hotkey_row.dart';
import 'package:hardline/features/voice/push_to_talk.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  const bound = Hotkey(modifiers: 0x0003, key: 0x76);

  Future<List<Hotkey>> pump(WidgetTester tester) async {
    final changes = <Hotkey>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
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

  testWidgets('Esc while recording clears the chord', (tester) async {
    final changes = await pump(tester);
    expect(find.byTooltip('Unbind'), findsNothing);

    await tester.tap(find.byType(OutlinedButton));
    await tester.pump();
    expect(find.text('Press a chord…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(changes, [const Hotkey.none()]);
  });

  testWidgets('the field grows with a long chord, up to half the row', (
    tester,
  ) async {
    Future<double> widthOf(Hotkey hotkey, {double row = 800}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Align(
              child: SizedBox(
                width: row,
                child: HotkeyRow(
                  label: 'Hide or show the overlay',
                  inline: 'only while the overlay is on',
                  hotkey: hotkey,
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      return tester.getSize(find.byType(OutlinedButton)).width;
    }

    const long = Hotkey(modifiers: 7, key: PushToTalkMouse.back);
    expect(await widthOf(const Hotkey(modifiers: 0, key: 0x76)), 120);
    expect(await widthOf(long), 280);
    expect(await widthOf(long, row: 400), 200);
    expect(await widthOf(long, row: 300), 150);
  });

  group('a mouse button in a chord', () {
    Future<List<Hotkey>> press(WidgetTester tester, int buttons) async {
      final changes = await pump(tester);
      await tester.tap(find.byType(OutlinedButton));
      await tester.pump();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(OutlinedButton)),
        kind: PointerDeviceKind.mouse,
        buttons: buttons,
      );
      await gesture.up();
      await tester.pump();
      return changes;
    }

    testWidgets('is a binding on its own', (tester) async {
      expect(await press(tester, kBackMouseButton), [
        const Hotkey(modifiers: 0, key: PushToTalkMouse.back),
      ]);
      expect(find.text('Press a chord…'), findsNothing);
    });

    testWidgets('counts away from the field too', (tester) async {
      final changes = await pump(tester);
      await tester.tap(find.byType(OutlinedButton));
      await tester.pump();
      for (var i = 0; i < 2; i++) {
        final gesture = await tester.startGesture(
          const Offset(5, 500),
          kind: PointerDeviceKind.mouse,
          buttons: kForwardMouseButton,
        );
        await gesture.up();
        await tester.pump();
      }
      // Once: recording ended with the first.
      expect(changes, [
        const Hotkey(modifiers: 0, key: PushToTalkMouse.forward),
      ]);
    });

    testWidgets('takes the held modifiers with it', (tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      expect(await press(tester, kForwardMouseButton), [
        const Hotkey(
          modifiers: HotkeyModifier.control,
          key: PushToTalkMouse.forward,
        ),
      ]);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });

    testWidgets('is not bound without the Windows or Command key held', (
      tester,
    ) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      expect(await press(tester, kBackMouseButton), isEmpty);
      expect(find.text(l10n.hotkeyOnlyModifiers), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    });

    testWidgets('cannot be the left or right one', (tester) async {
      expect(await press(tester, kSecondaryMouseButton), isEmpty);
      expect(find.text('Press a chord…'), findsOneWidget);
    });
  });

  group('single key, for push to talk', () {
    Future<List<Hotkey>> pumpSingle(WidgetTester tester) async {
      final changes = <Hotkey>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: HotkeyRow(
              label: 'Key',
              hotkey: const Hotkey.none(),
              keyOf: (key) => switch (pushToTalkKeyFor(key)) {
                final int vk => Hotkey(modifiers: 0, key: vk),
                null => null,
              },
              buttonOf: (buttons) => switch (pushToTalkButtonFor(buttons)) {
                final int vk => Hotkey(modifiers: 0, key: vk),
                null => null,
              },
              labelOf: (hotkey) => pushToTalkKeyLabel(hotkey.key),
              prompt: 'Press a key or mouse button…',
              onChanged: changes.add,
            ),
          ),
        ),
      );
      return changes;
    }

    testWidgets('a bare letter is a whole binding', (tester) async {
      final changes = await pumpSingle(tester);

      await tester.tap(find.byType(OutlinedButton));
      await tester.pump();
      expect(find.text('Press a key or mouse button…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.pump();

      expect(changes, [const Hotkey(modifiers: 0, key: 0x56)]);
    });

    testWidgets('a side mouse button pressed on the field', (tester) async {
      final changes = await pumpSingle(tester);

      await tester.tap(find.byType(OutlinedButton));
      await tester.pump();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(OutlinedButton)),
        kind: PointerDeviceKind.mouse,
        buttons: kBackMouseButton,
      );
      await gesture.up();
      await tester.pump();

      expect(changes, [const Hotkey(modifiers: 0, key: PushToTalkMouse.back)]);
    });

    testWidgets('a mouse button does nothing unless recording', (tester) async {
      final changes = await pumpSingle(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(OutlinedButton)),
        kind: PointerDeviceKind.mouse,
        buttons: kBackMouseButton,
      );
      await gesture.up();
      await tester.pump();

      expect(changes, isEmpty);
    });
  });
}
