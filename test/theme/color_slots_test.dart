// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/theme/app_theme_state.dart';
import 'package:hardline/theme/color_slots.dart';
import 'package:hardline/theme/palettes.dart';

void main() {
  group('palettes', () {
    // The map-based design means a palette can omit a slot and still compile.
    // That renders as magenta at runtime, which is exactly the kind of bug
    // that survives review, so it is asserted here instead.
    for (final entry in AppPalettes.byIdMap.entries) {
      test('"${entry.key}" defines every slot exactly once', () {
        expect(
          entry.value.slots.keys.toSet(),
          {
            for (final slot in ColorSlot.all)
              if (!ColorSlot.isInherited(slot)) slot,
          },
          reason: 'palette slots must match ColorSlot.all, less the inherited',
        );
        // And every slot, inherited or not, resolves to a real colour.
        for (final slot in ColorSlot.all) {
          expect(entry.value.slot(slot), isNot(const Color(0xFFFF00FF)));
        }
        expect(entry.value.avatarPalette, isNotEmpty);
      });
    }

    test('every preset id has a display label', () {
      expect(AppPalettes.labels.keys.toSet(), AppPalettes.byIdMap.keys.toSet());
    });

    test('default id resolves to a real palette', () {
      expect(AppPalettes.byIdMap.containsKey(AppPalettes.defaultId), isTrue);
    });

    test('unknown id falls back to dark rather than throwing', () {
      expect(AppPalettes.byId('nope'), AppPalettes.dark);
    });

    test('dark palettes report isDark, light does not', () {
      expect(AppPalettes.dark.isDark, isTrue);
      expect(AppPalettes.night.isDark, isTrue);
      expect(AppPalettes.day.isDark, isFalse);
      expect(AppPalettes.blueHour.isDark, isTrue);
      expect(AppPalettes.twilight.isDark, isTrue);
      expect(AppPalettes.seaLevel.isDark, isTrue);
      expect(AppPalettes.highContrast.isDark, isTrue);
      expect(AppPalettes.overcast.isDark, isFalse);
      expect(AppPalettes.logbook.isDark, isFalse);
    });

    // Text must stay readable on every surface and every hover or selection
    // it can sit on: WCAG AA for body text, links and text on the accent; the
    // AA level for large text for muted text, which is secondary by design.
    for (final entry in AppPalettes.byIdMap.entries) {
      test('"${entry.key}" keeps its text readable', () {
        final colors = entry.value;
        final surfaces = {
          'timeline': colors.timelineBackground,
          'room list': colors.roomSidebar,
          'space rail': colors.spaceRail,
          'card': colors.cardSurface,
          'menu': colors.floatingSurface,
          'message hover': colors.messageHover,
          'row hover': colors.listItemHover,
          'row selected': colors.listItemSelected,
          'card selected': colors.cardSelected,
          'mention': colors.mentionHoverBackground,
          'input': colors.inputBackground,
        };
        for (final MapEntry(key: name, value: surface) in surfaces.entries) {
          expect(
            _contrast(colors.textPrimary, surface),
            greaterThanOrEqualTo(4.5),
            reason: 'text on $name',
          );
          expect(
            _contrast(colors.textMuted, surface),
            greaterThanOrEqualTo(3.0),
            reason: 'muted text on $name',
          );
        }
        expect(
          _contrast(colors.textOnAccent, colors.accent),
          greaterThanOrEqualTo(4.5),
          reason: 'text on the accent',
        );
        expect(
          _contrast(colors.textLink, colors.timelineBackground),
          greaterThanOrEqualTo(4.5),
          reason: 'links',
        );
        expect(
          _contrast(colors.textLink, colors.mentionHoverBackground),
          greaterThanOrEqualTo(4.5),
          reason: 'links in a hovered mention',
        );
      });
    }
  });

  group('AppPalette', () {
    test('copyWith merges slots rather than replacing them', () {
      const red = Color(0xFFFF0000);
      final patched = AppPalettes.dark.copyWith(slots: {ColorSlot.accent: red});

      expect(patched.accent, red);
      // Every other slot must survive the merge.
      expect(patched.spaceRail, AppPalettes.dark.spaceRail);
      expect(patched.slots.length, AppPalettes.dark.slots.length);
    });

    test('lerp returns the endpoints at t=0 and t=1', () {
      const a = AppPalettes.dark;
      const b = AppPalettes.day;

      expect(a.lerp(b, 0), a);
      expect(a.lerp(b, 1), b);
    });

    test('lerp with a null other is a no-op', () {
      expect(AppPalettes.dark.lerp(null, 0.5), AppPalettes.dark);
    });

    test('equality is by value, not identity', () {
      final copy = AppPalettes.dark.copyWith();
      expect(copy, AppPalettes.dark);
      expect(copy.hashCode, AppPalettes.dark.hashCode);
    });

    test('applyOverrides ignores unknown slot names', () {
      final result = AppPalettes.dark.applyOverrides({
        'notARealSlot': 0xFF00FF00,
      });
      expect(result, AppPalettes.dark);
    });

    test('applyOverrides changes only the named slots', () {
      const green = Color(0xFF00FF00);
      final result = AppPalettes.dark.applyOverrides({
        ColorSlot.accent: green.toARGB32(),
      });

      expect(result.accent, green);
      expect(result.timelineBackground, AppPalettes.dark.timelineBackground);
    });

    test('diffFrom reports only what actually differs', () {
      const green = Color(0xFF00FF00);
      final patched = AppPalettes.dark.copyWith(
        slots: {ColorSlot.accent: green},
      );

      expect(patched.diffFrom(AppPalettes.dark), {
        ColorSlot.accent: green.toARGB32(),
      });
      expect(AppPalettes.dark.diffFrom(AppPalettes.dark), isEmpty);
    });

    test('avatarColorFor is stable for the same seed', () {
      final first = AppPalettes.dark.avatarColorFor('@alice:example.org');
      final second = AppPalettes.dark.avatarColorFor('@alice:example.org');
      expect(first, second);
      expect(AppPalettes.dark.avatarPalette, contains(first));
    });
  });

  group('AppThemeState', () {
    test('round-trips through JSON', () {
      const state = AppThemeState(
        presetId: 'hardline_day',
        overrides: {ColorSlot.accent: 0xFF00FF00},
        tooltipDelay: Duration(milliseconds: 850),
      );

      expect(AppThemeState.fromJson(state.toJson()), state);
    });

    test('resolve applies overrides on top of the preset', () {
      const state = AppThemeState(
        presetId: 'hardline_day',
        overrides: {ColorSlot.accent: 0xFF00FF00},
      );

      final colors = state.resolve();
      expect(colors.accent, const Color(0xFF00FF00));
      expect(colors.timelineBackground, AppPalettes.day.timelineBackground);
    });

    test('malformed JSON degrades to defaults instead of throwing', () {
      final state = AppThemeState.fromJson({
        'presetId': 42,
        'overrides': 'not a map',
        'tooltipDelayMs': 'soon',
      });

      expect(state.presetId, AppPalettes.defaultId);
      expect(state.overrides, isEmpty);
      expect(state.tooltipDelay, kDefaultTooltipDelay);
    });

    test('a blob written before tooltips existed still loads', () {
      final state = AppThemeState.fromJson({
        'presetId': 'hardline_day',
        'overrides': <String, int>{},
      });

      expect(state.tooltipDelay, kDefaultTooltipDelay);
    });

    // Clamped at parse time so a hand-edited value cannot produce tooltips that
    // never appear, which is indistinguishable from tooltips being broken.
    test('an absurd stored delay is clamped rather than obeyed', () {
      final state = AppThemeState.fromJson({'tooltipDelayMs': 600000});
      expect(state.tooltipDelay, kMaxTooltipDelay);

      final negative = AppThemeState.fromJson({'tooltipDelayMs': -5});
      expect(negative.tooltipDelay, Duration.zero);
    });

    // How the app actually resolves: the palette comes from the library, not
    // from the `const` map, so a theme the user built is reachable by an id
    // `AppPalettes` has never heard of.
    test('resolve prefers the base it is given over the preset id', () {
      const state = AppThemeState(presetId: 'hardline_day');
      final base = AppPalettes.dark.copyWith(
        slots: {ColorSlot.accent: const Color(0xFF00FF00)},
      );

      final colors = state.resolve(base: base);
      expect(colors.accent, const Color(0xFF00FF00));
      expect(colors.timelineBackground, AppPalettes.dark.timelineBackground);
    });

    test('a legacy override still applies on top of a library theme', () {
      const state = AppThemeState(
        presetId: 'a_theme_the_user_made',
        overrides: {ColorSlot.accent: 0xFF00FF00},
      );

      final colors = state.resolve(base: AppPalettes.day);
      expect(colors.accent, const Color(0xFF00FF00));
      expect(colors.timelineBackground, AppPalettes.day.timelineBackground);
    });

    test('overrides survive a preset change', () {
      const state = AppThemeState(overrides: {ColorSlot.accent: 0xFF00FF00});
      final switched = state.copyWith(presetId: 'hardline_day');

      expect(switched.resolve().accent, const Color(0xFF00FF00));
    });
  });

  group('avatar colours in the floating layouts', () {
    test('never the accent’s own hue', () {
      for (final palette in AppPalettes.byIdMap.values) {
        final colors = palette;
        final ramp = colors.avatarPaletteAwayFromAccent;
        expect(ramp, isNotEmpty);
        expect(ramp, isNot(contains(colors.accent)));
        final accentHue = HSVColor.fromColor(colors.accent).hue;
        for (final color in ramp) {
          final gap = (HSVColor.fromColor(color).hue - accentHue).abs();
          expect(gap, greaterThanOrEqualTo(AppPalette.accentHueGap));
        }
        for (var i = 0; i < 200; i++) {
          expect(ramp, contains(colors.avatarColorAwayFromAccent('@u$i:x')));
        }
      }
    });
  });

  // The concept's rule: on is a light neutral track, off a dark one, told
  // apart by lightness rather than colour; the accent stays for the one main
  // button of a page.
  group('switches', () {
    test('on is a light neutral on the default theme, not the accent', () {
      const colors = AppPalettes.dark;
      expect(colors.hasOwn(ColorSlot.switchOn), isFalse);
      expect(colors.switchOn, isNot(colors.accent));
      final hsv = HSVColor.fromColor(colors.switchOn);
      expect(hsv.saturation, lessThan(0.05));
      expect(hsv.value, closeTo(0.79, 0.03)); // #C9C9CE
      expect(colors.switchThumb, colors.textHeader);
    });

    for (final entry in AppPalettes.byIdMap.entries) {
      test('"${entry.key}" tells on from off by lightness', () {
        final colors = entry.value;
        final off = Color.alphaBlend(
          colors.textHeader.withValues(alpha: 0.16),
          colors.cardSurface,
        );
        expect(
          _contrast(colors.switchOn, off),
          greaterThanOrEqualTo(3.0),
          reason: 'on track against off track',
        );
        // The knob is the lighter of text and card on purpose, so it is light
        // on the light track of a dark theme and on the off track of a light
        // one; its shadow carries the edge there, as in the concept.
        expect(
          colors.switchThumb.computeLuminance(),
          greaterThanOrEqualTo(colors.switchOn.computeLuminance()),
          reason: 'a light knob',
        );
        expect(
          _contrast(colors.textOnSwitchOn, colors.switchOn),
          greaterThanOrEqualTo(4.5),
          reason: 'text on a chip that is on',
        );
      });
    }

    test('follows the text colour until a theme sets it', () {
      const white = Color(0xFFFFFFFF);
      final brighter = AppPalettes.dark.copyWith(
        slots: {ColorSlot.textHeader: white},
      );
      expect(brighter.switchOn, isNot(AppPalettes.dark.switchOn));

      final accented = AppPalettes.dark.applyOverrides({
        ColorSlot.switchOn: AppPalettes.dark.accent.toARGB32(),
      });
      expect(accented.switchOn, AppPalettes.dark.accent);
      expect(accented.diffFrom(AppPalettes.dark), {
        ColorSlot.switchOn: AppPalettes.dark.accent.toARGB32(),
      });
    });
  });
}

/// The WCAG contrast ratio of two opaque colours.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
}
