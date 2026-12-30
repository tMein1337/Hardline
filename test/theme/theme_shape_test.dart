// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/color_slots.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/shapes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:hardline/theme/theme_entry.dart';
import 'package:hardline/theme/theme_file.dart';
import 'package:hardline/theme/theme_shape.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const custom = ThemeShape(
    cornerStyle: CornerStyle.circular,
    cardRadius: 6,
    avatarShape: AvatarShape.squircle,
    cardBackground: CardBackground.translucent,
    callBackground: CallCardBackground.solid,
    translucency: 0.4,
  );

  group('ThemeShape', () {
    test('round-trips through JSON', () {
      expect(ThemeShape.fromJson(custom.toJson()), custom);
    });

    // A library or file from before shapes existed has no block at all.
    test('a missing block is the standard shape', () {
      expect(ThemeShape.fromJson(null), ThemeShape.standard);
      expect(ThemeShape.fromJson('nonsense'), ThemeShape.standard);
    });

    test('unknown names and wrong types fall back per field', () {
      final shape = ThemeShape.fromJson({
        'corners': 'hexagon',
        'cardRadius': 'big',
        'avatars': 'roundedSquare',
        'cardBackground': 42,
        'futureKey': true,
      });

      expect(shape.cornerStyle, ThemeShape.standard.cornerStyle);
      expect(shape.cardRadius, ThemeShape.standard.cardRadius);
      expect(shape.avatarShape, AvatarShape.roundedSquare);
      expect(shape.cardBackground, ThemeShape.standard.cardBackground);
    });

    test('numbers are clamped to the offered range', () {
      final shape = ThemeShape.fromJson({
        'cardRadius': 500,
        'translucency': -3,
      });

      expect(shape.cardRadius, kMaxCardRadius);
      expect(shape.translucency, 0);
    });

    test('the call setting never makes cards more expensive', () {
      const solid = ThemeShape(
        cardBackground: CardBackground.solid,
        callBackground: CallCardBackground.translucent,
      );
      expect(solid.effectiveBackground(inCall: true), CardBackground.solid);

      const blur = ThemeShape(callBackground: CallCardBackground.translucent);
      expect(blur.effectiveBackground(inCall: false), CardBackground.blur);
      expect(
        blur.effectiveBackground(inCall: true),
        CardBackground.translucent,
      );
    });
  });

  group('theme files', () {
    ThemeEntry entryWith(ThemeShape shape) => ThemeEntry.fromColors(
      id: 'x',
      name: 'Probe',
      colors: AppPalettes.dark,
    ).copyWith(shape: shape);

    test('carry the shape through export and import', () {
      final decoded = decodeThemeFile(encodeThemeFile(entryWith(custom)));
      expect(decoded.shape, custom);
    });

    test('a file without a shape block imports with the standard one', () {
      final json =
          jsonDecode(encodeThemeFile(entryWith(custom))) as Map<String, Object?>
            ..remove('shape');
      expect(decodeThemeFile(jsonEncode(json)).shape, ThemeShape.standard);
    });

    // Writing the derived value would freeze an inherited slot: imported
    // somewhere else, it would stop following the accent.
    test('an inherited slot nobody set is not written', () {
      final json =
          jsonDecode(encodeThemeFile(entryWith(ThemeShape.standard)))
              as Map<String, Object?>;
      final colors = json['colors']! as Map<String, Object?>;

      expect(colors.containsKey(ColorSlot.menuHighlight), isFalse);
      expect(colors.containsKey(ColorSlot.accent), isTrue);
    });

    test('an inherited slot somebody set is written and read back', () {
      final entry = entryWith(
        ThemeShape.standard,
      ).copyWith(colors: {ColorSlot.menuHighlight: 0xFF0000FF});
      final decoded = decodeThemeFile(encodeThemeFile(entry));

      expect(decoded.colors[ColorSlot.menuHighlight], 0xFF0000FF);
    });
  });

  group('AppShapes', () {
    test('follows the theme', () {
      final shapes = AppShapes.from(ThemeShape.standard);

      expect(shapes.rounded(), isA<RoundedSuperellipseBorder>());
      expect(shapes.avatar(34), const CircleBorder());
      expect(shapes.cardRadius, kDefaultCardRadius);
    });

    // Skia, which draws on Windows, makes a plain rounded rectangle of a
    // superellipse, but follows a path.
    testWidgets('a squircle avatar is drawn as a path', (tester) async {
      final squircle = AppShapes.from(
        const ThemeShape(avatarShape: AvatarShape.squircle),
      ).avatar(40);
      for (final shape in [
        squircle,
        squircle.copyWith(side: const BorderSide(width: 2)),
        // Halfway through an animation, as the speaking ring has it.
        ShapeBorder.lerp(
              squircle.copyWith(side: const BorderSide(width: 1)),
              squircle.copyWith(side: const BorderSide(width: 3)),
              0.5,
            )!
            as OutlinedBorder,
      ]) {
        await tester.pumpWidget(
          Center(
            child: Container(
              width: 40,
              height: 40,
              decoration: ShapeDecoration(
                color: const Color(0xFF336699),
                shape: shape,
              ),
            ),
          ),
        );
        final box = find.byType(Container);
        expect(box, paints..path(color: const Color(0xFF336699)));
        expect(box, isNot(paints..rsuperellipse()));
        if (shape.side.style != BorderStyle.none) {
          expect(
            box,
            paints
              ..path()
              ..path(style: PaintingStyle.stroke, strokeWidth: 2),
          );
        }
      }
    });

    // A superellipse with a radius of half its size is a circle, so the
    // squircle once looked exactly like "Round".
    test('each avatar shape has its own outline', () {
      for (final size in [20.0, 34.0, 72.0]) {
        // How far the outline reaches towards the corner, from the middle:
        // 0.71 for a circle, 1 for a square.
        double reach(AvatarShape avatar) {
          final path = AppShapes.from(
            ThemeShape(avatarShape: avatar),
          ).avatar(size).getOuterPath(Offset.zero & Size.square(size));
          var t = 0.0;
          while (path.contains(const Offset(1, 1) * (1 + t) * (size / 2))) {
            t += 0.005;
          }
          return t;
        }

        final round = reach(AvatarShape.round);
        final squircle = reach(AvatarShape.squircle);
        final square = reach(AvatarShape.roundedSquare);
        expect(squircle, greaterThan(round + 0.05), reason: 'size $size');
        expect(squircle, lessThan(square - 0.03), reason: 'size $size');
      }
    });
  });

  group('layout', () {
    Future<ProviderContainer> open([
      Map<String, Object> stored = const {},
    ]) async {
      SharedPreferences.setMockInitialValues(stored);
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('defaults to Simple', () async {
      final container = await open();
      expect(container.read(layoutProvider), AppLayout.simple);
    });

    test('is remembered', () async {
      final container = await open();
      await container
          .read(layoutProvider.notifier)
          .set(AppLayout.informationRich);

      expect(
        container.read(prefsProvider).getString('app_layout_v1'),
        'informationRich',
      );
    });

    test('the removed column layout opens Simple', () async {
      final container = await open({'app_layout_v1': 'legacy'});
      expect(container.read(layoutProvider), AppLayout.simple);
    });

    test('an unknown stored value falls back to the default', () async {
      final container = await open({'app_layout_v1': 'cinema'});
      expect(container.read(layoutProvider), AppLayout.simple);
    });
  });

  // Dialogs, fields and buttons once took their corners from the density
  // metrics, 2 to 6 px whatever the theme said, and looked square beside the
  // cards behind them.
  group('dialogs, fields and buttons follow the theme shape', () {
    for (final shape in const [
      ThemeShape.standard,
      ThemeShape(cornerStyle: CornerStyle.circular, cardRadius: 0),
    ]) {
      test('card radius ${shape.cardRadius}', () {
        final theme = buildThemeData(
          AppPalettes.dark,
          AppMetrics.standard,
          shape: shape,
        );
        final shapes = AppShapes.from(shape);
        final side = BorderSide(color: AppPalettes.dark.divider);
        final field =
            theme.inputDecorationTheme.enabledBorder! as OutlineInputBorder;

        expect(
          theme.dialogTheme.shape,
          shapes.rounded(shapes.cardRadius, side),
        );
        expect(field.borderRadius, BorderRadius.circular(shapes.rowRadius));
        expect(theme.filledButtonTheme.style!.shape!.resolve({}), shapes.row());
      });
    }
  });
}
