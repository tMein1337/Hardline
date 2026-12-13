// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The Simple colour view: four base colours, everything else worked out
/// from them.
library;

import 'package:flutter/painting.dart';

import 'color_slots.dart';

/// The four colours Simple shows, with the names it shows them by.
const simpleColorSlots = <String, String>{
  ColorSlot.accent: 'Accent',
  ColorSlot.timelineBackground: 'Background',
  ColorSlot.cardSurface: 'Cards',
  ColorSlot.textHeader: 'Text',
};

/// The most-used slots, grouped, for the Advanced view.
const advancedColorGroups = <String, List<String>>{
  'Cards and menus': [
    ColorSlot.cardSurface,
    ColorSlot.cardBorder,
    ColorSlot.menuSurface,
    ColorSlot.menuHighlight,
    ColorSlot.cardSelected,
  ],
  'Surfaces': [
    ColorSlot.timelineBackground,
    ColorSlot.listItemSelected,
    ColorSlot.listItemHover,
    ColorSlot.spaceRail,
    ColorSlot.roomSidebar,
  ],
  'Text': [
    ColorSlot.textHeader,
    ColorSlot.textPrimary,
    ColorSlot.textMuted,
    ColorSlot.textLink,
  ],
  'Accent and states': [
    ColorSlot.accent,
    ColorSlot.danger,
    ColorSlot.success,
    ColorSlot.warning,
    ColorSlot.unreadBadge,
  ],
};

Color _toward(Color from, Color to, double t) => Color.lerp(from, to, t)!;

Color _lightness(Color color, double delta) {
  final hsl = HSLColor.fromColor(color);
  return hsl.withLightness((hsl.lightness + delta).clamp(0.0, 1.0)).toColor();
}

/// Every slot Simple sets, from the four bases.
///
/// Hover and selection only move a little toward the text colour, so text
/// on them keeps its contrast.
Map<String, Color> deriveFromBases({
  required Color accent,
  required Color background,
  required Color cards,
  required Color text,
}) {
  final onAccent =
      (accent.computeLuminance() - text.computeLuminance()).abs() >
          (accent.computeLuminance() - background.computeLuminance()).abs()
      ? text
      : background;
  return {
    ColorSlot.accent: accent,
    ColorSlot.accentHover: _lightness(accent, 0.06),
    ColorSlot.accentPressed: _lightness(accent, -0.08),
    ColorSlot.menuHighlight: accent,
    ColorSlot.textOnAccent: onAccent,

    ColorSlot.timelineBackground: background,
    ColorSlot.roomSidebar: _lightness(background, -0.02),
    ColorSlot.spaceRail: _lightness(background, -0.04),
    ColorSlot.elevatedSurface: _toward(background, text, 0.04),
    ColorSlot.floatingSurface: _toward(background, text, 0.07),
    ColorSlot.inputBackground: _toward(background, text, 0.05),
    ColorSlot.messageHover: _toward(background, text, 0.03),

    ColorSlot.cardSurface: cards,
    ColorSlot.cardBorder: _toward(cards, text, 0.1),
    ColorSlot.menuSurface: _toward(cards, text, 0.06),
    ColorSlot.listItemSelected: _toward(cards, text, 0.1),
    ColorSlot.listItemHover: _toward(cards, text, 0.06),
    ColorSlot.attachmentCard: _toward(cards, text, 0.04),

    ColorSlot.textHeader: text,
    ColorSlot.textPrimary: _toward(text, background, 0.1),
    ColorSlot.textMuted: _toward(text, background, 0.45),
    ColorSlot.textFaint: _toward(text, background, 0.62),
    ColorSlot.divider: _toward(background, text, 0.1),
    ColorSlot.dividerStrong: _toward(background, text, 0.18),
  };
}
