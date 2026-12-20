// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/panes/appearance_pane.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/color_derivation.dart';
import 'package:hardline/theme/color_slots.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:hardline/theme/theme_library.dart';
import 'package:hardline/theme/theme_shape.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ProviderContainer container;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: ref.watch(themeDataProvider),
            home: const Scaffold(body: AppearancePane()),
          ),
        ),
      ),
    );
  }

  testWidgets('switches the layout', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Information-rich'));
    await tester.pump();

    expect(container.read(layoutProvider), AppLayout.informationRich);
  });

  testWidgets('each layout has its own options', (tester) async {
    await pump(tester);
    final dock = find.byKey(const Key('layout_dock_pinned'));
    expect(dock, findsNothing);
    expect(find.byKey(const Key('layout_show_live_now')), findsNothing);

    await tester.tap(find.text('Corners, avatars, pinned dock, window sizes'));
    await tester.pump();
    await tester.ensureVisible(dock);
    await tester.tap(dock);
    await tester.pump();
    expect(container.read(shellPrefsProvider).dockAutoHide, isFalse);

    await tester.tap(find.text('Information-rich'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('layout_show_live_now')));
    await tester.pump();
    expect(container.read(shellPrefsProvider).showLiveNow, isFalse);
  });

  testWidgets('a theme tile selects the theme', (tester) async {
    await pump(tester);
    final library = container.read(themeLibraryProvider);
    final other = library.entries.firstWhere(
      (e) => e.id != container.read(themeControllerProvider).presetId,
    );

    await tester.tap(find.byKey(Key('theme_tile_${other.id}')));
    await tester.pump();

    expect(container.read(themeControllerProvider).presetId, other.id);
  });

  testWidgets('a built-in theme shows its shape but will not change it', (
    tester,
  ) async {
    await pump(tester);

    expect(
      find.textContaining('Built-in themes can’t be changed'),
      findsWidgets,
    );
    // The controls are inert, so the tap is expected to land on nothing.
    await tester.tap(find.text('Solid').first, warnIfMissed: false);
    await tester.pump();

    final active = container.read(themeControllerProvider).presetId;
    expect(
      container.read(themeLibraryProvider).byId(active)!.shape,
      ThemeShape.standard,
    );
  });

  testWidgets('a theme of the user’s own changes shape', (tester) async {
    await pump(tester);
    final id = container
        .read(themeLibraryProvider.notifier)
        .duplicate(container.read(themeControllerProvider).presetId);
    await container.read(themeControllerProvider.notifier).setPreset(id);
    await tester.pump();

    // The first "Solid" is the everyday card background.
    await tester.tap(find.text('Solid').first);
    await tester.pump();

    expect(
      container.read(themeLibraryProvider).byId(id)!.shape.cardBackground,
      CardBackground.solid,
    );
    expect(
      find.textContaining('Built-in themes can’t be changed'),
      findsNothing,
    );
  });

  testWidgets('colors come in Simple, Advanced and Full', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('swatch_accent')), findsNothing);
    await tester.tap(find.text('Customize colors'));
    await tester.pump();
    expect(find.byKey(const Key('swatch_accent')), findsOneWidget);
    expect(find.text('Cards'), findsOneWidget);
    expect(find.byKey(const Key('swatch_voiceConnected')), findsNothing);

    await tester.tap(find.text('Advanced'));
    await tester.pump();
    expect(find.text('Cards and menus'), findsOneWidget);
    expect(find.byKey(const Key('swatch_menuHighlight')), findsOneWidget);

    await tester.tap(find.text('Full'));
    await tester.pump();
    expect(find.byKey(const Key('swatch_voiceConnected')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('color_search')), 'unread');
    await tester.pump();
    expect(find.byKey(const Key('swatch_voiceConnected')), findsNothing);
    expect(find.byKey(const Key('swatch_unreadBadge')), findsOneWidget);
  });

  testWidgets('a picked color lands in the selected slot of an own theme', (
    tester,
  ) async {
    await pump(tester);
    final id = container
        .read(themeLibraryProvider.notifier)
        .duplicate(container.read(themeControllerProvider).presetId);
    await container.read(themeControllerProvider.notifier).setPreset(id);
    await tester.pump();
    await tester.tap(find.text('Customize colors'));
    await tester.pump();
    await tester.tap(find.text('Advanced'));
    await tester.pump();

    await tester.tap(find.byKey(const Key('swatch_menuHighlight')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('color_chip_1')));
    await tester.pump();

    expect(
      container
          .read(themeLibraryProvider)
          .byId(id)!
          .colors[ColorSlot.menuHighlight],
      ColorChips.all[1].toARGB32(),
    );
  });

  test('Simple keeps text readable on hover and selection', () {
    for (final (background, cards, text) in [
      (
        const Color(0xFF151517),
        const Color(0xFF1E1E22),
        const Color(0xFFF5F5F7),
      ),
      (
        const Color(0xFFF6F4F1),
        const Color(0xFFFFFFFF),
        const Color(0xFF0C0C0A),
      ),
    ]) {
      final derived = deriveFromBases(
        accent: const Color(0xFFFF7A18),
        background: background,
        cards: cards,
        text: text,
      );
      for (final slot in [
        ColorSlot.listItemHover,
        ColorSlot.listItemSelected,
        ColorSlot.mentionHoverBackground,
      ]) {
        final a = derived[slot]!.computeLuminance();
        final b = text.computeLuminance();
        final ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05);
        expect(ratio, greaterThan(7), reason: slot);
      }
      // Links on a light plate stay readable in a hovered mention.
      if (background.computeLuminance() > 0.5) {
        final a = derived[ColorSlot.mentionHoverBackground]!.computeLuminance();
        final b = AppPalettes.day.textLink.computeLuminance();
        expect((max(a, b) + 0.05) / (min(a, b) + 0.05), greaterThan(4.5));
      }
      expect(derived[ColorSlot.textHeader], text);
      expect(derived[ColorSlot.menuHighlight], const Color(0xFFFF7A18));
    }
  });

  test('Simple keeps a mention wash picked by hand', () {
    Map<String, Color> derive(AppPalette current) => deriveFromBases(
      accent: const Color(0xFF00FF00),
      background: current.timelineBackground,
      cards: current.cardSurface,
      text: current.textHeader,
      current: current,
    );

    // A built-in's wash follows the new accent.
    expect(derive(AppPalettes.dark), contains(ColorSlot.mentionBackground));
    // One picked under Advanced stays.
    final own = AppPalettes.dark.copyWith(
      slots: {ColorSlot.mentionBackground: const Color(0xFF123456)},
    );
    expect(derive(own), isNot(contains(ColorSlot.mentionBackground)));
    expect(derive(own), isNot(contains(ColorSlot.mentionHoverBackground)));
  });
}
