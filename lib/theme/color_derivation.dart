// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The Simple colour view: four base colours, everything else worked out
/// from them.
library;

import 'package:flutter/painting.dart';

import 'color_slots.dart';
import 'palettes.dart';
import '../l10n/l10n.dart';

/// The four colours Simple shows, with the names it shows them by.
Map<String, String> get simpleColorSlots => <String, String>{
  ColorSlot.accent: l10n.accent,
  ColorSlot.timelineBackground: l10n.background,
  ColorSlot.cardSurface: l10n.cards,
  ColorSlot.textHeader: l10n.text,
};

/// The most-used slots, grouped, for the Advanced view.
Map<String, List<String>> get advancedColorGroups => <String, List<String>>{
  l10n.cardsMenus: [
    ColorSlot.cardSurface,
    ColorSlot.cardBorder,
    ColorSlot.menuSurface,
    ColorSlot.menuHighlight,
    ColorSlot.cardSelected,
  ],
  l10n.surfaces: [
    ColorSlot.timelineBackground,
    ColorSlot.listItemSelected,
    ColorSlot.listItemHover,
    ColorSlot.spaceRail,
    ColorSlot.roomSidebar,
  ],
  l10n.text: [
    ColorSlot.textHeader,
    ColorSlot.textPrimary,
    ColorSlot.textMuted,
    ColorSlot.textLink,
  ],
  l10n.accentStates: [
    ColorSlot.accent,
    ColorSlot.switchOn,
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

/// The wash that marks a message mentioning you, resting and hovered: [hue]
/// over [background], as the built-in themes have it. Lighter on a light
/// background, where links have to stay readable on it.
({Color rest, Color hover}) mentionWash(Color hue, Color background) {
  final light = background.computeLuminance() > 0.5;
  return (
    rest: _toward(background, hue, light ? 0.10 : 0.12),
    hover: _toward(background, hue, light ? 0.14 : 0.18),
  );
}

/// Every slot Simple sets, from the four bases.
///
/// Hover and selection only move a little toward the text colour, so text
/// on them keeps its contrast.
///
/// [current] is the theme being edited. Where it has a mention wash of its
/// own, one that neither its bases nor a built-in theme gave it, the wash is
/// left out, so a colour picked under Advanced survives a change in Simple.
Map<String, Color> deriveFromBases({
  required Color accent,
  required Color background,
  required Color cards,
  required Color text,
  AppPalette? current,
}) {
  final onAccent =
      (accent.computeLuminance() - text.computeLuminance()).abs() >
          (accent.computeLuminance() - background.computeLuminance()).abs()
      ? text
      : background;
  final wash = mentionWash(accent, background);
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
    // The only mark a mention gets, so it follows a changed background
    // instead of clashing with it.
    if (current == null || !_ownMentionWash(current)) ...{
      ColorSlot.mentionBackground: wash.rest,
      ColorSlot.mentionHoverBackground: wash.hover,
    },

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

/// Whether [palette]'s mention wash was picked by hand: not the one its own
/// bases derive, and not a built-in theme's.
bool _ownMentionWash(AppPalette palette) {
  final rest = palette.mentionBackground.toARGB32();
  final derived = mentionWash(palette.accent, palette.timelineBackground);
  if (rest == derived.rest.toARGB32()) return false;
  return !AppPalettes.byIdMap.values.any(
    (builtIn) => builtIn.mentionBackground.toARGB32() == rest,
  );
}
