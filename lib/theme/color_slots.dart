// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// Every semantic color slot the UI can ask for.
///
/// Widgets never name a hex value; they name a *role* from this list. The
/// concrete colors for each role live in `palettes.dart`, which is the
/// only file in the project allowed to contain hex literals.
///
/// Adding a slot is a four-step change: add the constant here, add it to
/// [ColorSlot.all], add a typed accessor on [AppPalette], and give it a
/// value in every palette. `color_slots_test.dart` enforces the last step.
///
/// The exception is an *inherited* slot (see [inherited]): it has no value of
/// its own until somebody sets one, and follows the slots it is derived from
/// until then. Palettes leave those out on purpose.
/// The wash that marks a message mentioning you, resting and hovered: [hue]
/// over [background], far enough from the grey hover tint to tell apart.
/// Lighter on a light background, where links have to stay readable on it.
({Color rest, Color hover}) mentionWash(Color hue, Color background) {
  final light = background.computeLuminance() > 0.5;
  return (
    rest: Color.lerp(background, hue, light ? 0.10 : 0.12)!,
    hover: Color.lerp(background, hue, light ? 0.14 : 0.18)!,
  );
}

abstract final class ColorSlot {
  // Surfaces, darkest to lightest.
  static const spaceRail = 'spaceRail';
  static const roomSidebar = 'roomSidebar';
  static const timelineBackground = 'timelineBackground';
  static const elevatedSurface = 'elevatedSurface';
  static const floatingSurface = 'floatingSurface';
  static const scrim = 'scrim';

  // Cards and menus (the floating layouts).
  //
  // All four are inherited: a theme made before cards existed gets cards that
  // match it, and a theme that changes its accent gets a menu highlight that
  // follows, until somebody gives the slot a colour of its own.
  static const cardSurface = 'cardSurface';
  static const cardBorder = 'cardBorder';
  static const menuSurface = 'menuSurface';
  static const menuHighlight = 'menuHighlight';

  /// The selected row inside a card (a room, a space, a tab). Follows the
  /// card, so a selection on a card is a lighter card rather than a tint.
  static const cardSelected = 'cardSelected';

  /// The track of a switch that is on. Inherited: a light neutral worked out
  /// from the text colour, so on and off differ by lightness rather than by
  /// hue and the accent stays for the one main action. A theme can set it
  /// back to the accent.
  static const switchOn = 'switchOn';

  // Interaction states.
  static const messageHover = 'messageHover';
  static const listItemHover = 'listItemHover';
  static const listItemSelected = 'listItemSelected';
  static const railIdle = 'railIdle';
  static const railHover = 'railHover';

  // Text.
  static const textPrimary = 'textPrimary';
  static const textHeader = 'textHeader';
  static const textMuted = 'textMuted';
  static const textFaint = 'textFaint';
  static const textLink = 'textLink';
  static const textOnAccent = 'textOnAccent';

  // Accent and semantic.
  static const accent = 'accent';
  static const accentHover = 'accentHover';
  static const accentPressed = 'accentPressed';
  static const danger = 'danger';
  static const success = 'success';
  static const warning = 'warning';

  // Mentions and unread.
  static const mentionBackground = 'mentionBackground';
  static const mentionHoverBackground = 'mentionHoverBackground';
  static const unreadBadge = 'unreadBadge';
  static const unreadBadgeText = 'unreadBadgeText';
  static const unreadDot = 'unreadDot';

  // Structure.
  static const divider = 'divider';
  static const dividerStrong = 'dividerStrong';
  static const scrollbarThumb = 'scrollbarThumb';
  static const scrollbarTrack = 'scrollbarTrack';

  // Inputs.
  static const inputBackground = 'inputBackground';
  static const inputBackgroundAlt = 'inputBackgroundAlt';
  static const inputBorder = 'inputBorder';
  static const inputBorderFocused = 'inputBorderFocused';

  // Attachments.
  //
  // `dropOverlay` is its own slot rather than a reuse of `scrim`: a black wash
  // over the chat reads as a modal dialog, not as "let go here".
  static const attachmentCard = 'attachmentCard';
  static const attachmentCardBorder = 'attachmentCardBorder';
  static const attachmentPlaceholder = 'attachmentPlaceholder';
  static const attachmentTray = 'attachmentTray';
  static const attachmentChip = 'attachmentChip';
  static const dropOverlay = 'dropOverlay';
  static const dropBorder = 'dropBorder';

  // Voice and video.
  //
  // Kept separate from the semantic slots above (rather than reusing `success`
  // and `danger`) so the call UI can be recolored on its own. Call state is its
  // own annunciator language here — green for a live call, amber for one
  // connecting — and folding it into the generic states would mean recoloring
  // every success message just to restyle a call.
  static const voiceConnected = 'voiceConnected';
  static const voiceConnecting = 'voiceConnecting';
  static const voiceError = 'voiceError';
  static const voiceSpeakingRing = 'voiceSpeakingRing';
  static const voiceMutedIcon = 'voiceMutedIcon';
  static const voiceDeafenedIcon = 'voiceDeafenedIcon';
  static const voiceParticipantRow = 'voiceParticipantRow';
  static const voiceParticipantRowHover = 'voiceParticipantRowHover';
  static const voiceControlBar = 'voiceControlBar';
  static const voiceControlIcon = 'voiceControlIcon';
  static const voiceControlIconActive = 'voiceControlIconActive';
  static const voiceControlDanger = 'voiceControlDanger';
  static const videoTileBackground = 'videoTileBackground';
  static const videoTilePlaceholder = 'videoTilePlaceholder';
  static const volumeSliderTrack = 'volumeSliderTrack';
  static const volumeSliderActive = 'volumeSliderActive';

  /// Drives the settings screen's picker list and validates palettes.
  static const List<String> all = [
    spaceRail,
    roomSidebar,
    timelineBackground,
    elevatedSurface,
    floatingSurface,
    scrim,
    cardSurface,
    cardBorder,
    menuSurface,
    menuHighlight,
    cardSelected,
    switchOn,
    messageHover,
    listItemHover,
    listItemSelected,
    railIdle,
    railHover,
    textPrimary,
    textHeader,
    textMuted,
    textFaint,
    textLink,
    textOnAccent,
    accent,
    accentHover,
    accentPressed,
    danger,
    success,
    warning,
    mentionBackground,
    mentionHoverBackground,
    unreadBadge,
    unreadBadgeText,
    unreadDot,
    divider,
    dividerStrong,
    scrollbarThumb,
    scrollbarTrack,
    inputBackground,
    inputBackgroundAlt,
    inputBorder,
    inputBorderFocused,
    attachmentCard,
    attachmentCardBorder,
    attachmentPlaceholder,
    attachmentTray,
    attachmentChip,
    dropOverlay,
    dropBorder,
    voiceConnected,
    voiceConnecting,
    voiceError,
    voiceSpeakingRing,
    voiceMutedIcon,
    voiceDeafenedIcon,
    voiceParticipantRow,
    voiceParticipantRowHover,
    voiceControlBar,
    voiceControlIcon,
    voiceControlIconActive,
    voiceControlDanger,
    videoTileBackground,
    videoTilePlaceholder,
    volumeSliderTrack,
    volumeSliderActive,
  ];

  /// Slots that follow other slots until they are given a colour of their own,
  /// mapped to the slots they are worked out from.
  ///
  /// The first entry of each list is the one a settings screen names ("follows
  /// Accent"); the rest only take part in the mix.
  static const Map<String, List<String>> inherited = {
    cardSurface: [elevatedSurface],
    cardBorder: [cardSurface, textHeader],
    menuSurface: [cardSurface, textHeader],
    menuHighlight: [accent],
    cardSelected: [cardSurface, textHeader],
    switchOn: [textHeader, cardSurface],
    // The wash is the only mark of a message that mentions you, so it
    // follows the accent and the timeline until it has a colour of its own.
    mentionBackground: [accent, timelineBackground],
    mentionHoverBackground: [accent, timelineBackground],
  };

  static bool isInherited(String slot) => inherited.containsKey(slot);

  /// The value of the inherited [slot], worked out from the palette [read].
  ///
  /// Borders and menus are the card colour pulled a little towards the text
  /// colour, so they stay visible on a dark theme and a light one alike
  /// without either needing its own rule.
  static Color derive(String slot, Color Function(String slot) read) {
    switch (slot) {
      case cardSurface:
        return read(elevatedSurface);
      case cardBorder:
        return Color.lerp(read(cardSurface), read(textHeader), 0.10)!;
      case menuSurface:
        return Color.lerp(read(cardSurface), read(textHeader), 0.06)!;
      case menuHighlight:
        return read(accent);
      case cardSelected:
        return Color.lerp(read(cardSurface), read(textHeader), 0.10)!;
      case switchOn:
        // #C9C9CE-ish on the default dark theme: light, but far enough from
        // the text colour that the knob (see [AppPalette.switchThumb]) stands
        // out on it.
        return Color.lerp(read(textHeader), read(cardSurface), 0.20)!;
      case mentionBackground:
        return mentionWash(read(accent), read(timelineBackground)).rest;
      case mentionHoverBackground:
        return mentionWash(read(accent), read(timelineBackground)).hover;
    }
    throw ArgumentError.value(slot, 'slot', 'is not an inherited slot');
  }

  /// Human-readable label of [slot], in the app's language.
  static String labelOf(String slot) => switch (slot) {
    spaceRail => l10n.colorSlotSpaceRail,
    roomSidebar => l10n.colorSlotRoomSidebar,
    timelineBackground => l10n.colorSlotTimelineBackground,
    elevatedSurface => l10n.colorSlotElevatedSurface,
    floatingSurface => l10n.colorSlotFloatingSurface,
    scrim => l10n.colorSlotScrim,
    cardSurface => l10n.colorSlotCardSurface,
    cardBorder => l10n.colorSlotCardBorder,
    menuSurface => l10n.colorSlotMenuSurface,
    menuHighlight => l10n.colorSlotMenuHighlight,
    cardSelected => l10n.colorSlotCardSelected,
    switchOn => l10n.colorSlotSwitchOn,
    messageHover => l10n.colorSlotMessageHover,
    listItemHover => l10n.colorSlotListItemHover,
    listItemSelected => l10n.colorSlotListItemSelected,
    railIdle => l10n.colorSlotRailIdle,
    railHover => l10n.colorSlotRailHover,
    textPrimary => l10n.colorSlotTextPrimary,
    textHeader => l10n.colorSlotTextHeader,
    textMuted => l10n.colorSlotTextMuted,
    textFaint => l10n.colorSlotTextFaint,
    textLink => l10n.colorSlotTextLink,
    textOnAccent => l10n.colorSlotTextOnAccent,
    accent => l10n.colorSlotAccent,
    accentHover => l10n.colorSlotAccentHover,
    accentPressed => l10n.colorSlotAccentPressed,
    danger => l10n.colorSlotDanger,
    success => l10n.colorSlotSuccess,
    warning => l10n.colorSlotWarning,
    mentionBackground => l10n.colorSlotMentionBackground,
    mentionHoverBackground => l10n.colorSlotMentionHoverBackground,
    unreadBadge => l10n.colorSlotUnreadBadge,
    unreadBadgeText => l10n.colorSlotUnreadBadgeText,
    unreadDot => l10n.colorSlotUnreadDot,
    divider => l10n.colorSlotDivider,
    dividerStrong => l10n.colorSlotDividerStrong,
    scrollbarThumb => l10n.colorSlotScrollbarThumb,
    scrollbarTrack => l10n.colorSlotScrollbarTrack,
    inputBackground => l10n.colorSlotInputBackground,
    inputBackgroundAlt => l10n.colorSlotInputBackgroundAlt,
    inputBorder => l10n.colorSlotInputBorder,
    inputBorderFocused => l10n.colorSlotInputBorderFocused,
    attachmentCard => l10n.colorSlotAttachmentCard,
    attachmentCardBorder => l10n.colorSlotAttachmentCardBorder,
    attachmentPlaceholder => l10n.colorSlotAttachmentPlaceholder,
    attachmentTray => l10n.colorSlotAttachmentTray,
    attachmentChip => l10n.colorSlotAttachmentChip,
    dropOverlay => l10n.colorSlotDropOverlay,
    dropBorder => l10n.colorSlotDropBorder,
    voiceConnected => l10n.colorSlotVoiceConnected,
    voiceConnecting => l10n.colorSlotVoiceConnecting,
    voiceError => l10n.colorSlotVoiceError,
    voiceSpeakingRing => l10n.colorSlotVoiceSpeakingRing,
    voiceMutedIcon => l10n.colorSlotVoiceMutedIcon,
    voiceDeafenedIcon => l10n.colorSlotVoiceDeafenedIcon,
    voiceParticipantRow => l10n.colorSlotVoiceParticipantRow,
    voiceParticipantRowHover => l10n.colorSlotVoiceParticipantRowHover,
    voiceControlBar => l10n.colorSlotVoiceControlBar,
    voiceControlIcon => l10n.colorSlotVoiceControlIcon,
    voiceControlIconActive => l10n.colorSlotVoiceControlIconActive,
    voiceControlDanger => l10n.colorSlotVoiceControlDanger,
    videoTileBackground => l10n.colorSlotVideoTileBackground,
    videoTilePlaceholder => l10n.colorSlotVideoTilePlaceholder,
    volumeSliderTrack => l10n.colorSlotVolumeSliderTrack,
    volumeSliderActive => l10n.colorSlotVolumeSliderActive,
    _ => _derivedLabel(slot),
  };

  /// "timelineBackground" → "Timeline background", for a slot without a
  /// translated label.
  static String _derivedLabel(String slot) {
    final withSpaces = slot.replaceAllMapped(
      RegExp('[A-Z]'),
      (m) => ' ${m[0]!.toLowerCase()}',
    );
    return withSpaces[0].toUpperCase() + withSpaces.substring(1);
  }
}

/// The app's color palette, attached to [ThemeData.extensions].
///
/// Colors are held in a map keyed by [ColorSlot] rather than as individual
/// fields. That keeps [lerp], [copyWith], [applyOverrides] and JSON generic, so
/// adding a slot cannot silently miss one of them — a bug class that is
/// invisible at runtime because the app keeps working with a stale color.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({required this.slots, required this.avatarPalette});

  /// Slot name (see [ColorSlot]) to color. Treat as immutable.
  final Map<String, Color> slots;

  /// Deterministic fallback colors for users with no avatar.
  final List<Color> avatarPalette;

  /// Loud magenta so a missing slot is obvious on screen rather than silently
  /// rendering as transparent or black.
  static const _missing = Color(0xFFFF00FF);

  Color slot(String name) {
    final color = slots[name];
    if (color != null) return color;
    if (ColorSlot.isInherited(name)) return ColorSlot.derive(name, slot);
    assert(false, 'AppPalette is missing slot "$name"');
    return _missing;
  }

  /// Whether [name] has a colour of its own here, rather than following the
  /// slots it inherits from.
  bool hasOwn(String name) => slots.containsKey(name);

  /// Picks a stable avatar color for [seed] (a user or room id).
  Color avatarColorFor(String seed) =>
      avatarPalette[seed.hashCode.abs() % avatarPalette.length];

  /// [avatarColorFor] for the floating layouts, which keep the accent for
  /// what it marks (send, menu highlight) and never give it to a person.
  ///
  /// Leaves out every palette colour whose hue is within [accentHueGap]
  /// degrees of the accent, so a theme's own palette still decides the rest.
  /// A grey accent, or a palette that would be left empty, changes nothing.
  Color avatarColorAwayFromAccent(String seed) {
    final ramp = avatarPaletteAwayFromAccent;
    return ramp[seed.hashCode.abs() % ramp.length];
  }

  /// The colours [avatarColorAwayFromAccent] picks from.
  List<Color> get avatarPaletteAwayFromAccent {
    final accentHsv = HSVColor.fromColor(accent);
    if (accentHsv.saturation < 0.25) return avatarPalette;
    final kept = [
      for (final color in avatarPalette)
        if (_hueGap(HSVColor.fromColor(color).hue, accentHsv.hue) >=
            accentHueGap)
          color,
    ];
    return kept.isEmpty ? avatarPalette : kept;
  }

  /// Orange and gold sit 16° apart; red is 23° from the default orange.
  static const accentHueGap = 20.0;

  static double _hueGap(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  // ── Typed accessors ────────────────────────────────────────────────────
  Color get spaceRail => slot(ColorSlot.spaceRail);
  Color get roomSidebar => slot(ColorSlot.roomSidebar);
  Color get timelineBackground => slot(ColorSlot.timelineBackground);
  Color get elevatedSurface => slot(ColorSlot.elevatedSurface);
  Color get floatingSurface => slot(ColorSlot.floatingSurface);
  Color get scrim => slot(ColorSlot.scrim);

  Color get cardSurface => slot(ColorSlot.cardSurface);
  Color get cardBorder => slot(ColorSlot.cardBorder);
  Color get menuSurface => slot(ColorSlot.menuSurface);
  Color get menuHighlight => slot(ColorSlot.menuHighlight);
  Color get cardSelected => slot(ColorSlot.cardSelected);
  Color get switchOn => slot(ColorSlot.switchOn);

  /// The knob of a switch: the lighter of the text and card colours, so it is
  /// a light knob on a dark theme and a light theme alike, and the track
  /// behind it (light or dark, on or off) decides the state.
  Color get switchThumb =>
      textHeader.computeLuminance() >= cardSurface.computeLuminance()
      ? textHeader
      : cardSurface;

  /// Text on a [switchOn] fill (a day chip that is on, say): whichever of the
  /// text and card colours stands further from it in lightness.
  Color get textOnSwitchOn {
    final fill = switchOn.computeLuminance();
    return (textHeader.computeLuminance() - fill).abs() >=
            (cardSurface.computeLuminance() - fill).abs()
        ? textHeader
        : cardSurface;
  }

  Color get messageHover => slot(ColorSlot.messageHover);
  Color get listItemHover => slot(ColorSlot.listItemHover);
  Color get listItemSelected => slot(ColorSlot.listItemSelected);
  Color get railIdle => slot(ColorSlot.railIdle);
  Color get railHover => slot(ColorSlot.railHover);

  Color get textPrimary => slot(ColorSlot.textPrimary);
  Color get textHeader => slot(ColorSlot.textHeader);
  Color get textMuted => slot(ColorSlot.textMuted);
  Color get textFaint => slot(ColorSlot.textFaint);
  Color get textLink => slot(ColorSlot.textLink);
  Color get textOnAccent => slot(ColorSlot.textOnAccent);

  Color get accent => slot(ColorSlot.accent);
  Color get accentHover => slot(ColorSlot.accentHover);
  Color get accentPressed => slot(ColorSlot.accentPressed);
  Color get danger => slot(ColorSlot.danger);
  Color get success => slot(ColorSlot.success);
  Color get warning => slot(ColorSlot.warning);

  Color get mentionBackground => slot(ColorSlot.mentionBackground);
  Color get mentionHoverBackground => slot(ColorSlot.mentionHoverBackground);
  Color get unreadBadge => slot(ColorSlot.unreadBadge);
  Color get unreadBadgeText => slot(ColorSlot.unreadBadgeText);
  Color get unreadDot => slot(ColorSlot.unreadDot);

  Color get divider => slot(ColorSlot.divider);
  Color get dividerStrong => slot(ColorSlot.dividerStrong);
  Color get scrollbarThumb => slot(ColorSlot.scrollbarThumb);
  Color get scrollbarTrack => slot(ColorSlot.scrollbarTrack);

  Color get inputBackground => slot(ColorSlot.inputBackground);
  Color get inputBackgroundAlt => slot(ColorSlot.inputBackgroundAlt);
  Color get inputBorder => slot(ColorSlot.inputBorder);
  Color get inputBorderFocused => slot(ColorSlot.inputBorderFocused);

  Color get attachmentCard => slot(ColorSlot.attachmentCard);
  Color get attachmentCardBorder => slot(ColorSlot.attachmentCardBorder);
  Color get attachmentPlaceholder => slot(ColorSlot.attachmentPlaceholder);
  Color get attachmentTray => slot(ColorSlot.attachmentTray);
  Color get attachmentChip => slot(ColorSlot.attachmentChip);
  Color get dropOverlay => slot(ColorSlot.dropOverlay);
  Color get dropBorder => slot(ColorSlot.dropBorder);

  Color get voiceConnected => slot(ColorSlot.voiceConnected);
  Color get voiceConnecting => slot(ColorSlot.voiceConnecting);
  Color get voiceError => slot(ColorSlot.voiceError);
  Color get voiceSpeakingRing => slot(ColorSlot.voiceSpeakingRing);
  Color get voiceMutedIcon => slot(ColorSlot.voiceMutedIcon);
  Color get voiceDeafenedIcon => slot(ColorSlot.voiceDeafenedIcon);
  Color get voiceParticipantRow => slot(ColorSlot.voiceParticipantRow);
  Color get voiceParticipantRowHover =>
      slot(ColorSlot.voiceParticipantRowHover);
  Color get voiceControlBar => slot(ColorSlot.voiceControlBar);
  Color get voiceControlIcon => slot(ColorSlot.voiceControlIcon);
  Color get voiceControlIconActive => slot(ColorSlot.voiceControlIconActive);
  Color get voiceControlDanger => slot(ColorSlot.voiceControlDanger);
  Color get videoTileBackground => slot(ColorSlot.videoTileBackground);
  Color get videoTilePlaceholder => slot(ColorSlot.videoTilePlaceholder);
  Color get volumeSliderTrack => slot(ColorSlot.volumeSliderTrack);
  Color get volumeSliderActive => slot(ColorSlot.volumeSliderActive);

  /// True when the palette reads as dark, used to pick a [Brightness].
  bool get isDark => timelineBackground.computeLuminance() < 0.5;

  /// Whether text is darker than what it lies on. In a theme in the middle
  /// tones [isDark] does not say so, and what goes under text has to know.
  bool get hasDarkText =>
      textPrimary.computeLuminance() < timelineBackground.computeLuminance();

  // ── ThemeExtension ─────────────────────────────────────────────────────
  @override
  AppPalette copyWith({Map<String, Color>? slots, List<Color>? avatarPalette}) {
    return AppPalette(
      // Merged, not replaced: callers pass only the slots they are changing.
      slots: slots == null ? this.slots : {...this.slots, ...slots},
      avatarPalette: avatarPalette ?? this.avatarPalette,
    );
  }

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null || t <= 0) return this;
    if (t >= 1) return other;
    return AppPalette(
      // The union, so a slot one side sets and the other inherits still
      // travels: the inheriting side contributes its derived value.
      slots: {
        for (final name in {...slots.keys, ...other.slots.keys})
          name: Color.lerp(slot(name), other.slot(name), t)!,
      },
      avatarPalette: [
        for (var i = 0; i < avatarPalette.length; i++)
          Color.lerp(
            avatarPalette[i],
            i < other.avatarPalette.length
                ? other.avatarPalette[i]
                : avatarPalette[i],
            t,
          )!,
      ],
    );
  }

  // ── Customization support ──────────────────────────────────────────────

  /// Applies user overrides on top of this palette. Unknown slot names are
  /// ignored so a stale saved preference can never crash startup.
  AppPalette applyOverrides(Map<String, int> overrides) {
    if (overrides.isEmpty) return this;
    final patch = <String, Color>{};
    for (final entry in overrides.entries) {
      if (ColorSlot.all.contains(entry.key)) {
        patch[entry.key] = Color(entry.value);
      }
    }
    return patch.isEmpty ? this : copyWith(slots: patch);
  }

  /// The sparse set of slots where this palette differs from [base] — what a
  /// settings screen persists, so preset changes still show through.
  Map<String, int> diffFrom(AppPalette base) => {
    for (final name in slots.keys)
      if (slot(name) != base.slot(name)) name: slot(name).toARGB32(),
  };

  Map<String, int> toJson() => {
    for (final entry in slots.entries) entry.key: entry.value.toARGB32(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppPalette &&
          mapEquals(slots, other.slots) &&
          listEquals(avatarPalette, other.avatarPalette);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(
      slots.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAll(avatarPalette),
  );
}
