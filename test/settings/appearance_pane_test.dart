// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/settings/panes/appearance_pane.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/color_derivation.dart';
import 'package:hardline/theme/color_slots.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/shapes.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:hardline/theme/theme_library.dart';
import 'package:hardline/theme/theme_shape.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ProviderContainer container;

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1400, 2400),
    Locale locale = const Locale('en'),
    double textScaler = 1,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: ref.watch(themeDataProvider),
            locale: locale,
            localizationsDelegates: kLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScaler)),
              child: L10nScope(child: child),
            ),
            home: const Scaffold(body: AppearancePane()),
          ),
        ),
      ),
    );
  }

  final preview = find.byKey(const Key('live_preview'));
  final editor = find.byKey(const Key('slot_editor'));

  Future<String> ownTheme(WidgetTester tester) async {
    final id = container
        .read(themeLibraryProvider.notifier)
        .duplicate(container.read(themeControllerProvider).presetId);
    await container.read(themeControllerProvider.notifier).setPreset(id);
    await tester.pump();
    return id;
  }

  Future<void> scrollToFullColors(WidgetTester tester) async {
    final more = find.text(l10n.customizeColors);
    await tester.ensureVisible(more);
    await tester.pump();
    await tester.tap(more);
    await tester.pump();
    final full = find.text(l10n.full);
    await tester.ensureVisible(full);
    await tester.pump();
    await tester.tap(full);
    await tester.pump();
    await tester.ensureVisible(find.byKey(Key('swatch_${ColorSlot.all.last}')));
    await tester.pump();
  }

  for (final height in [900.0, 450.0]) {
    testWidgets('the preview and editor stay in view at $height', (
      tester,
    ) async {
      await pump(tester, size: Size(1240, height));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(editor).dy, lessThanOrEqualTo(height));
      await scrollToFullColors(tester);

      expect(find.text('Appearance').hitTestable(), findsNothing);
      expect(tester.getTopLeft(preview).dy, greaterThanOrEqualTo(0));
      expect(tester.getSize(preview).height, greaterThan(100));
      expect(tester.getBottomLeft(editor).dy, lessThanOrEqualTo(height));

      // Still usable where it is pinned.
      await tester.tap(find.byKey(Key('swatch_${ColorSlot.all.last}')));
      await tester.pump();
      expect(
        find.descendant(
          of: editor,
          matching: find.text(ColorSlot.labelOf(ColorSlot.all.last)),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, size, phone) in [
    ('the smallest window', const Size(692, 560), false),
    ('a phone', const Size(390, 700), true),
  ]) {
    testWidgets('$name keeps preview and editor in a card on top', (
      tester,
    ) async {
      debugPhoneLayoutEverywhere = phone;
      addTearDown(() => debugPhoneLayoutEverywhere = false);
      await pump(tester, size: size);
      final id = await ownTheme(tester);
      await scrollToFullColors(tester);

      expect(find.text('Appearance').hitTestable(), findsNothing);
      expect(find.descendant(of: editor, matching: preview), findsOneWidget);
      final card = tester.getRect(editor);
      expect(card.top, 12);
      expect(card.bottom, lessThan(size.height / 2));
      // Clear of the Esc pill, which a phone does not have.
      expect(card.right, lessThanOrEqualTo(size.width - (phone ? 12 : 100)));

      final slot = ColorSlot.all.last;
      await tester.tap(find.byKey(Key('swatch_$slot')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('color_chip_1')));
      await tester.pump();
      expect(
        container.read(themeLibraryProvider).byId(id)!.colors[slot],
        ColorChips.all[1].toARGB32(),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('focus in the pinned editor leaves the page where it is', (
    tester,
  ) async {
    await pump(tester, size: const Size(1240, 900));
    await scrollToFullColors(tester);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final before = position.pixels;
    expect(before, greaterThan(0));

    for (final policy in ScrollPositionAlignmentPolicy.values) {
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('slot_editor_custom'))),
        alignmentPolicy: policy,
      );
      await tester.pump();
      expect(position.pixels, before);
    }
  });

  for (final size in const [Size(692, 560), Size(390, 700), Size(1240, 700)]) {
    testWidgets('Tab comes back to the pinned editor at $size', (tester) async {
      debugPhoneLayoutEverywhere = size.width < 600;
      addTearDown(() => debugPhoneLayoutEverywhere = false);
      await pump(tester, size: size);
      await ownTheme(tester);
      await scrollToFullColors(tester);
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pump();
      final custom = find.byKey(const Key('slot_editor_custom'));
      var visits = 0;
      for (var i = 0; i < 80; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (Focus.of(
          tester.element(
            find.descendant(of: custom, matching: find.byType(Text)),
          ),
        ).hasPrimaryFocus) {
          visits++;
        }
      }
      expect(visits, greaterThan(1));
    });
  }

  for (final size in const [Size(692, 560), Size(390, 700), Size(1240, 700)]) {
    testWidgets('Tab and Shift+Tab only stop in view at $size', (tester) async {
      debugPhoneLayoutEverywhere = size.width < 600;
      addTearDown(() => debugPhoneLayoutEverywhere = false);
      await pump(tester, size: size);
      await ownTheme(tester);
      final fold = find.text(l10n.importExportEditThemes);
      await tester.ensureVisible(fold);
      await tester.pump();
      await tester.tap(fold);
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(const Key('slot_editor_custom')),
            matching: find.byType(Text),
          ),
        ),
      ).requestFocus();
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();

      for (var i = 0; i < 60; i++) {
        final back = i >= 30;
        if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        final node = FocusManager.instance.primaryFocus!;
        final inCard = find
            .ancestor(
              of: find.byElementPredicate((e) => e == node.context),
              matching: editor,
            )
            .evaluate()
            .isNotEmpty;
        final top = size.width < 1000 && !inCard
            ? tester.getRect(editor).bottom
            : 0;
        expect(node.rect.top, greaterThan(top - 1), reason: 'stop $i');
        expect(node.rect.bottom, lessThan(size.height + 1), reason: 'stop $i');
      }
    });
  }

  testWidgets('focus coming back after a dialog leaves the page where it is', (
    tester,
  ) async {
    await pump(tester, size: const Size(1240, 500));
    await ownTheme(tester);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    final slider = FocusManager.instance.primaryFocus!;
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    expect(position.pixels, greaterThan(0));
    position.jumpTo(0);
    await tester.pump();

    await tester.tap(find.byKey(const Key('slot_editor_custom')));
    await tester.pumpAndSettle();
    expect(slider.hasPrimaryFocus, isFalse);
    Navigator.of(tester.element(find.byType(Dialog))).pop();
    await tester.pumpAndSettle();
    expect(slider.hasPrimaryFocus, isTrue);
    expect(position.pixels, 0);
  });

  testWidgets('Tab goes down the page in one column', (tester) async {
    await pump(tester, size: const Size(692, 560));
    await ownTheme(tester);
    // Opened late, so its buttons join the focus tree after the sliders.
    final fold = find.text(l10n.importExportEditThemes);
    await tester.ensureVisible(fold);
    await tester.pump();
    await tester.tap(fold);
    await tester.pumpAndSettle();
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pump();

    final stops = {
      for (final key in ['slot_editor_custom', 'theme_duplicate', 'text_scale'])
        key: <int>[],
    };
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!.context!;
      focused.visitAncestorElements((element) {
        if (element.widget.key case ValueKey(
          :final String value,
        ) when stops.containsKey(value)) {
          stops[value]!.add(i);
          return false;
        }
        return true;
      });
    }
    final [card, themes, slider] = [for (final at in stops.values) at.first];
    expect(card, lessThan(themes));
    expect(themes, lessThan(slider));
  });

  testWidgets('large text leaves the preview pinned in two columns', (
    tester,
  ) async {
    await pump(tester, size: const Size(1240, 560), textScaler: 0.9);
    await ownTheme(tester);
    container.read(themeControllerProvider.notifier).setTextScale(1.5);
    await tester.pumpAndSettle();
    await scrollToFullColors(tester);
    expect(tester.getTopLeft(preview).dy, greaterThanOrEqualTo(0));
    expect(tester.getSize(preview).height, greaterThan(80));
    expect(tester.getBottomLeft(editor).dy, lessThanOrEqualTo(560));
    expect(tester.takeException(), isNull);
  });

  testWidgets('an editor too tall to pin scrolls along whole', (tester) async {
    await pump(tester, size: const Size(1041, 960), textScaler: 2.25);
    container.read(themeControllerProvider.notifier).setTextScale(1.5);
    await tester.pumpAndSettle();
    // Rows of the page itself run out of room at this size.
    while (tester.takeException() != null) {}
    expect(tester.getSize(preview).height, greaterThan(100));
    final before = tester.getTopLeft(editor).dy;
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(300);
    await tester.pump();
    while (tester.takeException() != null) {}
    expect(tester.getTopLeft(editor).dy, before - 300);
  });

  testWidgets('the page keeps its place when the columns change', (
    tester,
  ) async {
    await pump(tester, size: const Size(1100, 700));
    await scrollToFullColors(tester);
    for (final width in [1000.0, 1100.0]) {
      tester.view.physicalSize = Size(width, 700);
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      expect(position.pixels, greaterThan(300), reason: 'at $width');
    }
  });

  testWidgets('picking a found color on a phone brings the editor back', (
    tester,
  ) async {
    debugPhoneLayoutEverywhere = true;
    addTearDown(() => debugPhoneLayoutEverywhere = false);
    await pump(tester, size: const Size(390, 700));
    await ownTheme(tester);
    await scrollToFullColors(tester);
    final search = find.byKey(const Key('color_search'));
    await tester.ensureVisible(search);
    await tester.pump();
    await tester.tap(search);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    await tester.enterText(search, 'scrim');
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);

    final swatch = find.byKey(const Key('swatch_${ColorSlot.scrim}'));
    await tester.ensureVisible(swatch);
    await tester.pump();
    await tester.tap(swatch);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.getRect(editor).top, 12);
  });

  testWidgets('a mouse can drag to the last color on a phone', (tester) async {
    debugPhoneLayoutEverywhere = true;
    addTearDown(() => debugPhoneLayoutEverywhere = false);
    await pump(tester, size: const Size(390, 700));
    await ownTheme(tester);
    final last = find.byKey(Key('color_chip_${ColorChips.all.length - 1}'));
    expect(last.hitTestable(), findsNothing);
    await tester.drag(
      find.byKey(const Key('color_chip_strip')),
      const Offset(-400, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(last.hitTestable(), findsOneWidget);
  });

  // An overflow fails the test on its own.
  for (final locale in ['en', 'de']) {
    for (final scale in [1.0, 1.5]) {
      for (final size in const [
        Size(352, 700), // a browser window 600 px wide
        Size(520, 700), // and 768
        Size(692, 560),
        Size(1042, 700),
      ]) {
        // Other rows of the page run out of room there.
        if (scale > 1 && size.width < 400) continue;
        testWidgets('the editor fits $size, $locale, text at $scale', (
          tester,
        ) async {
          // The test font is about twice as wide as the real one.
          await pump(
            tester,
            size: size,
            locale: Locale(locale),
            textScaler: 0.6,
          );
          final id = await ownTheme(tester);
          container.read(themeControllerProvider.notifier).setTextScale(scale);
          await tester.pumpAndSettle();
          await scrollToFullColors(tester);
          // A long name, and one that can be reverted once it has a color.
          final swatch = find.byKey(
            const Key('swatch_${ColorSlot.mentionHoverBackground}'),
          );
          await tester.ensureVisible(swatch);
          await tester.pump();
          await tester.tap(swatch);
          await tester.pump();
          final height = tester.getSize(editor).height;
          final chip = find.byKey(
            Key('color_chip_${ColorChips.all.length - 1}'),
          );
          await tester.tap(chip);
          await tester.pump();
          expect(
            container
                .read(themeLibraryProvider)
                .byId(id)!
                .colors[ColorSlot.mentionHoverBackground],
            ColorChips.all.last.toARGB32(),
          );
          // Nothing moves under the pointer when Revert becomes available.
          expect(tester.getSize(editor).height, height);
          expect(tester.getBottomLeft(chip).dx, greaterThan(0));
          expect(
            tester.getBottomRight(chip).dx,
            lessThanOrEqualTo(tester.getTopRight(editor).dx),
          );
          if (size.width == 692) expect(tester.getRect(editor).top, 12);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('a card that would cover most of the page is not pinned', (
    tester,
  ) async {
    await pump(tester, size: const Size(352, 430), textScaler: 0.6);
    await ownTheme(tester);
    await tester.pumpAndSettle();
    expect(tester.getSize(editor).height, greaterThan(430 / 2 - 24));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(editor.hitTestable(), findsNothing);
  });

  testWidgets('the preview scrolls along where it cannot fit', (tester) async {
    await pump(tester, size: const Size(1240, 300));
    final before = tester.getTopLeft(preview).dy;
    await tester.drag(find.text('Layout'.toUpperCase()), const Offset(0, -200));
    await tester.pump();
    expect(tester.getTopLeft(preview).dy, lessThan(before - 100));
    expect(tester.takeException(), isNull);
  });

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

  testWidgets('each avatar option shows the shape avatars get', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('more_shape')));
    await tester.pumpAndSettle();

    for (final (avatar, label) in [
      (AvatarShape.round, l10n.round),
      (AvatarShape.squircle, l10n.squircle),
      (AvatarShape.roundedSquare, l10n.roundedSquare),
    ]) {
      final expected = AppShapes.from(
        ThemeShape(avatarShape: avatar),
      ).avatar(20);
      final icon = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is ShapeDecoration &&
            (w.decoration as ShapeDecoration).shape == expected,
      );
      // The chip: the innermost row around the label.
      final chips = find.text(label).evaluate().map((text) {
        Element? row;
        text.visitAncestorElements((e) {
          if (e.widget is Row) row = e;
          return row == null;
        });
        return row!.widget;
      });
      expect(
        chips.where(
          (chip) => find
              .descendant(of: find.byWidget(chip), matching: icon)
              .evaluate()
              .isNotEmpty,
        ),
        hasLength(1),
        reason: label,
      );
    }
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
      ]) {
        final a = derived[slot]!.computeLuminance();
        final b = text.computeLuminance();
        final ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05);
        expect(ratio, greaterThan(7), reason: slot);
      }
      expect(derived[ColorSlot.textHeader], text);
      expect(derived[ColorSlot.menuHighlight], const Color(0xFFFF7A18));
    }
  });
}
