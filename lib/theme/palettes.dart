// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'color_slots.dart';

/// The built-in palettes.
///
/// This is the ONLY file in the project that may contain hex color literals.
/// Everywhere else, widgets read roles through `context.colors`. Keeping the
/// values here is what lets a settings screen recolor the whole app later
/// without touching a single widget.
///
/// A palette must define every slot in [ColorSlot.all]; the theme test
/// asserts this, because a missing slot renders as loud magenta at runtime.
///
/// ## The design language
///
/// Hardline is styled after an airliner glass cockpit: a black panel, data in
/// white, and a small vocabulary of saturated instrument colours that always
/// mean the same thing wherever they appear.
///
///   orange  — the accent. Selection, focus, the app's own voice.
///   green   — normal / engaged. A call that is up, a device that is verified.
///   amber   — caution. Something in progress or needing attention.
///   red     — warning. Failure, mute, an unread you were named in.
///   cyan    — reference information. Links and inert annotations.
///
/// Surfaces are near-black and separated by very little luminance, the way a
/// bezel is separated from a display; structure comes from thin rules and from
/// the accent, not from a staircase of greys.
///
/// The palettes after the first three swap the accent and the tint of the
/// surfaces, but keep that vocabulary: green, amber and red mean the same in
/// every one of them, and the link colour stays apart from the accent.
abstract final class AppPalettes {
  /// The app default: a lit flight deck at night.
  static const dark = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFF0A0A0B),
      ColorSlot.roomSidebar: Color(0xFF101012),
      ColorSlot.timelineBackground: Color(0xFF151517),
      ColorSlot.elevatedSurface: Color(0xFF1E1E21),
      // Darker than every other surface: a menu reads as a bezel laid on top
      // of the panel rather than as a lighter card floating above it.
      ColorSlot.floatingSurface: Color(0xFF08080A),
      ColorSlot.scrim: Color(0xCC000000),

      ColorSlot.messageHover: Color(0xFF1B1B1E),
      ColorSlot.listItemHover: Color(0xFF1F1F23),
      // Warm rather than neutral: a selected row is tinted towards the accent,
      // which is what "armed" looks like on a mode control panel.
      ColorSlot.listItemSelected: Color(0xFF2A2118),
      ColorSlot.railIdle: Color(0xFF17171A),
      ColorSlot.railHover: Color(0xFFFF7A18),

      ColorSlot.textPrimary: Color(0xFFD6D6D9),
      ColorSlot.textHeader: Color(0xFFF5F5F7),
      ColorSlot.textMuted: Color(0xFF8A8A92),
      ColorSlot.textFaint: Color(0xFF5E5E66),
      ColorSlot.textLink: Color(0xFF4FC3F7),
      // Black on orange. The accent is bright enough that white on it is the
      // weaker pairing, and dark-on-amber is how a caption on a lit annunciator
      // actually reads.
      ColorSlot.textOnAccent: Color(0xFF0A0A0B),

      ColorSlot.accent: Color(0xFFFF7A18),
      ColorSlot.accentHover: Color(0xFFFF8F3C),
      ColorSlot.accentPressed: Color(0xFFD8620F),
      ColorSlot.danger: Color(0xFFFF3B30),
      ColorSlot.success: Color(0xFF2ECC71),
      ColorSlot.warning: Color(0xFFFFB302),

      ColorSlot.mentionBackground: Color(0xFF241A10),
      ColorSlot.mentionHoverBackground: Color(0xFF2E2114),
      ColorSlot.mentionBar: Color(0xFFFF7A18),
      ColorSlot.unreadBadge: Color(0xFFFF3B30),
      ColorSlot.unreadBadgeText: Color(0xFFFFFFFF),
      ColorSlot.unreadDot: Color(0xFFFF7A18),

      ColorSlot.divider: Color(0xFF232327),
      ColorSlot.dividerStrong: Color(0xFF000000),
      ColorSlot.scrollbarThumb: Color(0xFF35353B),
      ColorSlot.scrollbarTrack: Color(0xFF0F0F11),

      ColorSlot.inputBackground: Color(0xFF1A1A1D),
      ColorSlot.inputBackgroundAlt: Color(0xFF0C0C0E),
      ColorSlot.inputBorder: Color(0xFF2A2A2F),
      ColorSlot.inputBorderFocused: Color(0xFFFF7A18),

      ColorSlot.attachmentCard: Color(0xFF141416),
      ColorSlot.attachmentCardBorder: Color(0xFF26262B),
      ColorSlot.attachmentPlaceholder: Color(0xFF1A1A1D),
      ColorSlot.attachmentTray: Color(0xFF111113),
      ColorSlot.attachmentChip: Color(0xFF1C1C20),
      ColorSlot.dropOverlay: Color(0xE60A0A0B),
      ColorSlot.dropBorder: Color(0xFFFF7A18),

      // Annunciator language: green is normal, amber is caution, red is
      // warning. The speaking ring is the accent instead of green, so "someone
      // is talking" is not competing with "the call is up".
      ColorSlot.voiceConnected: Color(0xFF2ECC71),
      ColorSlot.voiceConnecting: Color(0xFFFFB302),
      ColorSlot.voiceError: Color(0xFFFF3B30),
      ColorSlot.voiceSpeakingRing: Color(0xFFFF7A18),
      ColorSlot.voiceMutedIcon: Color(0xFFFF3B30),
      ColorSlot.voiceDeafenedIcon: Color(0xFFFF3B30),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFF1F1F23),
      ColorSlot.voiceControlBar: Color(0xFF0C0C0E),
      ColorSlot.voiceControlIcon: Color(0xFF9A9AA2),
      ColorSlot.voiceControlIconActive: Color(0xFFFF7A18),
      ColorSlot.voiceControlDanger: Color(0xFFFF3B30),
      ColorSlot.videoTileBackground: Color(0xFF000000),
      ColorSlot.videoTilePlaceholder: Color(0xFF111113),
      ColorSlot.volumeSliderTrack: Color(0xFF2A2A2F),
      ColorSlot.volumeSliderActive: Color(0xFFFF7A18),
    },
    avatarPalette: _avatarRamp,
  );

  /// Dimmed for a dark room: the same layout with the panel brightness turned
  /// down, which is what the cockpit does on a night sector.
  static const night = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFF050506),
      ColorSlot.roomSidebar: Color(0xFF090909),
      ColorSlot.timelineBackground: Color(0xFF0C0C0D),
      ColorSlot.elevatedSurface: Color(0xFF141416),
      ColorSlot.floatingSurface: Color(0xFF000000),
      ColorSlot.scrim: Color(0xE0000000),

      ColorSlot.messageHover: Color(0xFF121213),
      ColorSlot.listItemHover: Color(0xFF161618),
      ColorSlot.listItemSelected: Color(0xFF20180F),
      ColorSlot.railIdle: Color(0xFF101011),
      ColorSlot.railHover: Color(0xFFC85E10),

      ColorSlot.textPrimary: Color(0xFFB4B4B8),
      ColorSlot.textHeader: Color(0xFFDCDCE0),
      ColorSlot.textMuted: Color(0xFF70707A),
      ColorSlot.textFaint: Color(0xFF4B4B54),
      ColorSlot.textLink: Color(0xFF3B9BC7),
      ColorSlot.textOnAccent: Color(0xFF050506),

      ColorSlot.accent: Color(0xFFC85E10),
      ColorSlot.accentHover: Color(0xFFE07020),
      ColorSlot.accentPressed: Color(0xFF9E4A0C),
      ColorSlot.danger: Color(0xFFC72E26),
      ColorSlot.success: Color(0xFF229E56),
      ColorSlot.warning: Color(0xFFC78A02),

      ColorSlot.mentionBackground: Color(0xFF1B140C),
      ColorSlot.mentionHoverBackground: Color(0xFF241A0F),
      ColorSlot.mentionBar: Color(0xFFC85E10),
      ColorSlot.unreadBadge: Color(0xFFC72E26),
      ColorSlot.unreadBadgeText: Color(0xFFE8E8EA),
      ColorSlot.unreadDot: Color(0xFFC85E10),

      ColorSlot.divider: Color(0xFF1A1A1D),
      ColorSlot.dividerStrong: Color(0xFF000000),
      ColorSlot.scrollbarThumb: Color(0xFF28282D),
      ColorSlot.scrollbarTrack: Color(0xFF090909),

      ColorSlot.inputBackground: Color(0xFF121214),
      ColorSlot.inputBackgroundAlt: Color(0xFF060607),
      ColorSlot.inputBorder: Color(0xFF1F1F23),
      ColorSlot.inputBorderFocused: Color(0xFFC85E10),

      ColorSlot.attachmentCard: Color(0xFF0F0F10),
      ColorSlot.attachmentCardBorder: Color(0xFF1D1D21),
      ColorSlot.attachmentPlaceholder: Color(0xFF141416),
      ColorSlot.attachmentTray: Color(0xFF0B0B0C),
      ColorSlot.attachmentChip: Color(0xFF151517),
      ColorSlot.dropOverlay: Color(0xE6050506),
      ColorSlot.dropBorder: Color(0xFFC85E10),

      ColorSlot.voiceConnected: Color(0xFF229E56),
      ColorSlot.voiceConnecting: Color(0xFFC78A02),
      ColorSlot.voiceError: Color(0xFFC72E26),
      ColorSlot.voiceSpeakingRing: Color(0xFFC85E10),
      ColorSlot.voiceMutedIcon: Color(0xFFC72E26),
      ColorSlot.voiceDeafenedIcon: Color(0xFFC72E26),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFF161618),
      ColorSlot.voiceControlBar: Color(0xFF060607),
      ColorSlot.voiceControlIcon: Color(0xFF7E7E86),
      ColorSlot.voiceControlIconActive: Color(0xFFC85E10),
      ColorSlot.voiceControlDanger: Color(0xFFC72E26),
      ColorSlot.videoTileBackground: Color(0xFF000000),
      ColorSlot.videoTilePlaceholder: Color(0xFF0B0B0C),
      ColorSlot.volumeSliderTrack: Color(0xFF1F1F23),
      ColorSlot.volumeSliderActive: Color(0xFFC85E10),
    },
    avatarPalette: _avatarRampNight,
  );

  /// For a sunlit desk. Included mainly to prove the theming layer is not
  /// secretly hardcoded for dark surfaces.
  static const day = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFFD8D6D2),
      ColorSlot.roomSidebar: Color(0xFFE8E6E2),
      ColorSlot.timelineBackground: Color(0xFFF6F4F1),
      ColorSlot.elevatedSurface: Color(0xFFFFFFFF),
      ColorSlot.floatingSurface: Color(0xFFFFFFFF),
      ColorSlot.scrim: Color(0x99000000),

      ColorSlot.messageHover: Color(0xFFEFEDE9),
      ColorSlot.listItemHover: Color(0xFFDEDCD7),
      ColorSlot.listItemSelected: Color(0xFFFBE3CC),
      ColorSlot.railIdle: Color(0xFFEFEDE9),
      ColorSlot.railHover: Color(0xFFC2560A),

      ColorSlot.textPrimary: Color(0xFF23231F),
      ColorSlot.textHeader: Color(0xFF0C0C0A),
      ColorSlot.textMuted: Color(0xFF5C5C56),
      ColorSlot.textFaint: Color(0xFF83837B),
      ColorSlot.textLink: Color(0xFF0A6E9E),
      ColorSlot.textOnAccent: Color(0xFFFFFFFF),

      ColorSlot.accent: Color(0xFFC2560A),
      ColorSlot.accentHover: Color(0xFFA84A08),
      ColorSlot.accentPressed: Color(0xFF8C3D06),
      ColorSlot.danger: Color(0xFFC0261D),
      ColorSlot.success: Color(0xFF1B7A42),
      ColorSlot.warning: Color(0xFF9A6A00),

      ColorSlot.mentionBackground: Color(0xFFFDF0E1),
      ColorSlot.mentionHoverBackground: Color(0xFFFAE5CE),
      ColorSlot.mentionBar: Color(0xFFC2560A),
      ColorSlot.unreadBadge: Color(0xFFC0261D),
      ColorSlot.unreadBadgeText: Color(0xFFFFFFFF),
      ColorSlot.unreadDot: Color(0xFFC2560A),

      ColorSlot.divider: Color(0xFFD5D3CE),
      ColorSlot.dividerStrong: Color(0xFFB6B4AE),
      ColorSlot.scrollbarThumb: Color(0xFFB6B4AE),
      ColorSlot.scrollbarTrack: Color(0xFFE8E6E2),

      ColorSlot.inputBackground: Color(0xFFFFFFFF),
      ColorSlot.inputBackgroundAlt: Color(0xFFFFFFFF),
      ColorSlot.inputBorder: Color(0xFFC7C5BF),
      ColorSlot.inputBorderFocused: Color(0xFFC2560A),

      ColorSlot.attachmentCard: Color(0xFFFFFFFF),
      ColorSlot.attachmentCardBorder: Color(0xFFD5D3CE),
      ColorSlot.attachmentPlaceholder: Color(0xFFE8E6E2),
      ColorSlot.attachmentTray: Color(0xFFEFEDE9),
      ColorSlot.attachmentChip: Color(0xFFFFFFFF),
      ColorSlot.dropOverlay: Color(0xE6F6F4F1),
      ColorSlot.dropBorder: Color(0xFFC2560A),

      ColorSlot.voiceConnected: Color(0xFF1B7A42),
      ColorSlot.voiceConnecting: Color(0xFF9A6A00),
      ColorSlot.voiceError: Color(0xFFC0261D),
      ColorSlot.voiceSpeakingRing: Color(0xFFC2560A),
      ColorSlot.voiceMutedIcon: Color(0xFFC0261D),
      ColorSlot.voiceDeafenedIcon: Color(0xFFC0261D),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFFDEDCD7),
      ColorSlot.voiceControlBar: Color(0xFFE8E6E2),
      ColorSlot.voiceControlIcon: Color(0xFF5C5C56),
      ColorSlot.voiceControlIconActive: Color(0xFFC2560A),
      ColorSlot.voiceControlDanger: Color(0xFFC0261D),
      ColorSlot.videoTileBackground: Color(0xFF1A1A1A),
      ColorSlot.videoTilePlaceholder: Color(0xFFD8D6D2),
      ColorSlot.volumeSliderTrack: Color(0xFFC7C5BF),
      ColorSlot.volumeSliderActive: Color(0xFFC2560A),
    },
    avatarPalette: _avatarRampDay,
  );

  /// Navy panels and a blue accent: the sky just after sunset.
  static const blueHour = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFF0B0D13),
      ColorSlot.roomSidebar: Color(0xFF0E1219),
      ColorSlot.timelineBackground: Color(0xFF12161F),
      ColorSlot.elevatedSurface: Color(0xFF1D212A),
      ColorSlot.floatingSurface: Color(0xFF07090C),
      ColorSlot.scrim: Color(0xCC000000),

      ColorSlot.messageHover: Color(0xFF1A1E27),
      ColorSlot.listItemHover: Color(0xFF21242D),
      ColorSlot.listItemSelected: Color(0xFF19263C),
      ColorSlot.railIdle: Color(0xFF191B21),
      ColorSlot.railHover: Color(0xFF4A90FF),

      ColorSlot.textPrimary: Color(0xFFD3D9E4),
      ColorSlot.textHeader: Color(0xFFF2F5FA),
      ColorSlot.textMuted: Color(0xFF8892A4),
      ColorSlot.textFaint: Color(0xFF5F687A),
      ColorSlot.textLink: Color(0xFF5CD0E6),
      ColorSlot.textOnAccent: Color(0xFF0B0F17),

      ColorSlot.accent: Color(0xFF4A90FF),
      ColorSlot.accentHover: Color(0xFF69A3FF),
      ColorSlot.accentPressed: Color(0xFF1C74FF),
      ColorSlot.danger: Color(0xFFFF5A52),
      ColorSlot.success: Color(0xFF34D17A),
      ColorSlot.warning: Color(0xFFFFB84D),

      ColorSlot.mentionBackground: Color(0xFF172133),
      ColorSlot.mentionHoverBackground: Color(0xFF1A273E),
      ColorSlot.mentionBar: Color(0xFF4A90FF),
      ColorSlot.unreadBadge: Color(0xFFFF5A52),
      ColorSlot.unreadBadgeText: Color(0xFFFFFFFF),
      ColorSlot.unreadDot: Color(0xFF4A90FF),

      ColorSlot.divider: Color(0xFF242831),
      ColorSlot.dividerStrong: Color(0xFF000000),
      ColorSlot.scrollbarThumb: Color(0xFF363A42),
      ColorSlot.scrollbarTrack: Color(0xFF0E1219),

      ColorSlot.inputBackground: Color(0xFF191D26),
      ColorSlot.inputBackgroundAlt: Color(0xFF0A0C11),
      ColorSlot.inputBorder: Color(0xFF2B2F37),
      ColorSlot.inputBorderFocused: Color(0xFF4A90FF),

      ColorSlot.attachmentCard: Color(0xFF10141C),
      ColorSlot.attachmentCardBorder: Color(0xFF262A33),
      ColorSlot.attachmentPlaceholder: Color(0xFF1B1F28),
      ColorSlot.attachmentTray: Color(0xFF0E1118),
      ColorSlot.attachmentChip: Color(0xFF1D212A),
      ColorSlot.dropOverlay: Color(0xE60B0D13),
      ColorSlot.dropBorder: Color(0xFF4A90FF),

      ColorSlot.voiceConnected: Color(0xFF34D17A),
      ColorSlot.voiceConnecting: Color(0xFFFFB84D),
      ColorSlot.voiceError: Color(0xFFFF5A52),
      ColorSlot.voiceSpeakingRing: Color(0xFF4A90FF),
      ColorSlot.voiceMutedIcon: Color(0xFFFF5A52),
      ColorSlot.voiceDeafenedIcon: Color(0xFFFF5A52),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFF21242D),
      ColorSlot.voiceControlBar: Color(0xFF0A0C11),
      ColorSlot.voiceControlIcon: Color(0xFF9BA4B4),
      ColorSlot.voiceControlIconActive: Color(0xFF4A90FF),
      ColorSlot.voiceControlDanger: Color(0xFFFF5A52),
      ColorSlot.videoTileBackground: Color(0xFF000000),
      ColorSlot.videoTilePlaceholder: Color(0xFF0E1118),
      ColorSlot.volumeSliderTrack: Color(0xFF2B2F37),
      ColorSlot.volumeSliderActive: Color(0xFF4A90FF),
    },
    avatarPalette: _avatarRamp,
  );

  /// Plum-grey panels and a violet accent.
  static const twilight = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFF0E0C11),
      ColorSlot.roomSidebar: Color(0xFF121017),
      ColorSlot.timelineBackground: Color(0xFF17141D),
      ColorSlot.elevatedSurface: Color(0xFF221F28),
      ColorSlot.floatingSurface: Color(0xFF09080C),
      ColorSlot.scrim: Color(0xCC000000),

      ColorSlot.messageHover: Color(0xFF1F1C25),
      ColorSlot.listItemHover: Color(0xFF25222B),
      ColorSlot.listItemSelected: Color(0xFF2A233A),
      ColorSlot.railIdle: Color(0xFF1C1A1F),
      ColorSlot.railHover: Color(0xFFA784FF),

      ColorSlot.textPrimary: Color(0xFFDAD4E3),
      ColorSlot.textHeader: Color(0xFFF6F2FA),
      ColorSlot.textMuted: Color(0xFF958EA2),
      ColorSlot.textFaint: Color(0xFF655F71),
      ColorSlot.textLink: Color(0xFF5CD0E6),
      ColorSlot.textOnAccent: Color(0xFF120E18),

      ColorSlot.accent: Color(0xFFA784FF),
      ColorSlot.accentHover: Color(0xFFBDA3FF),
      ColorSlot.accentPressed: Color(0xFF8656FF),
      ColorSlot.danger: Color(0xFFFF5A6A),
      ColorSlot.success: Color(0xFF3FCF8E),
      ColorSlot.warning: Color(0xFFFFBF47),

      ColorSlot.mentionBackground: Color(0xFF241E31),
      ColorSlot.mentionHoverBackground: Color(0xFF2B243D),
      ColorSlot.mentionBar: Color(0xFFA784FF),
      ColorSlot.unreadBadge: Color(0xFFFF5A6A),
      ColorSlot.unreadBadgeText: Color(0xFFFFFFFF),
      ColorSlot.unreadDot: Color(0xFFA784FF),

      ColorSlot.divider: Color(0xFF29262F),
      ColorSlot.dividerStrong: Color(0xFF000000),
      ColorSlot.scrollbarThumb: Color(0xFF3B3840),
      ColorSlot.scrollbarTrack: Color(0xFF121017),

      ColorSlot.inputBackground: Color(0xFF1E1B24),
      ColorSlot.inputBackgroundAlt: Color(0xFF0D0B10),
      ColorSlot.inputBorder: Color(0xFF302C35),
      ColorSlot.inputBorderFocused: Color(0xFFA784FF),

      ColorSlot.attachmentCard: Color(0xFF15121A),
      ColorSlot.attachmentCardBorder: Color(0xFF2B2831),
      ColorSlot.attachmentPlaceholder: Color(0xFF201D26),
      ColorSlot.attachmentTray: Color(0xFF121017),
      ColorSlot.attachmentChip: Color(0xFF221F28),
      ColorSlot.dropOverlay: Color(0xE60E0C11),
      ColorSlot.dropBorder: Color(0xFFA784FF),

      ColorSlot.voiceConnected: Color(0xFF3FCF8E),
      ColorSlot.voiceConnecting: Color(0xFFFFBF47),
      ColorSlot.voiceError: Color(0xFFFF5A6A),
      ColorSlot.voiceSpeakingRing: Color(0xFFA784FF),
      ColorSlot.voiceMutedIcon: Color(0xFFFF5A6A),
      ColorSlot.voiceDeafenedIcon: Color(0xFFFF5A6A),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFF25222B),
      ColorSlot.voiceControlBar: Color(0xFF0D0B10),
      ColorSlot.voiceControlIcon: Color(0xFFA6A0B2),
      ColorSlot.voiceControlIconActive: Color(0xFFA784FF),
      ColorSlot.voiceControlDanger: Color(0xFFFF5A6A),
      ColorSlot.videoTileBackground: Color(0xFF000000),
      ColorSlot.videoTilePlaceholder: Color(0xFF121017),
      ColorSlot.volumeSliderTrack: Color(0xFF302C35),
      ColorSlot.volumeSliderActive: Color(0xFFA784FF),
    },
    avatarPalette: _avatarRamp,
  );

  /// Deep teal panels and a teal accent; links turn blue so they stay apart from it.
  static const seaLevel = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFF090E0E),
      ColorSlot.roomSidebar: Color(0xFF0C1213),
      ColorSlot.timelineBackground: Color(0xFF0F1718),
      ColorSlot.elevatedSurface: Color(0xFF1A2223),
      ColorSlot.floatingSurface: Color(0xFF06090A),
      ColorSlot.scrim: Color(0xCC000000),

      ColorSlot.messageHover: Color(0xFF171F20),
      ColorSlot.listItemHover: Color(0xFF1E2626),
      ColorSlot.listItemSelected: Color(0xFF112E2C),
      ColorSlot.railIdle: Color(0xFF171C1C),
      ColorSlot.railHover: Color(0xFF1FC8B4),

      ColorSlot.textPrimary: Color(0xFFD0DCDC),
      ColorSlot.textHeader: Color(0xFFF0F7F7),
      ColorSlot.textMuted: Color(0xFF839595),
      ColorSlot.textFaint: Color(0xFF586868),
      ColorSlot.textLink: Color(0xFF7FB2FF),
      ColorSlot.textOnAccent: Color(0xFF061211),

      ColorSlot.accent: Color(0xFF1FC8B4),
      ColorSlot.accentHover: Color(0xFF28DEC8),
      ColorSlot.accentPressed: Color(0xFF19A090),
      ColorSlot.danger: Color(0xFFFF5C55),
      ColorSlot.success: Color(0xFF4ADB6E),
      ColorSlot.warning: Color(0xFFFFB547),

      ColorSlot.mentionBackground: Color(0xFF102726),
      ColorSlot.mentionHoverBackground: Color(0xFF11302E),
      ColorSlot.mentionBar: Color(0xFF1FC8B4),
      ColorSlot.unreadBadge: Color(0xFFFF5C55),
      ColorSlot.unreadBadgeText: Color(0xFFFFFFFF),
      ColorSlot.unreadDot: Color(0xFF1FC8B4),

      ColorSlot.divider: Color(0xFF21292A),
      ColorSlot.dividerStrong: Color(0xFF000000),
      ColorSlot.scrollbarThumb: Color(0xFF333B3C),
      ColorSlot.scrollbarTrack: Color(0xFF0C1213),

      ColorSlot.inputBackground: Color(0xFF161E1F),
      ColorSlot.inputBackgroundAlt: Color(0xFF080D0D),
      ColorSlot.inputBorder: Color(0xFF283031),
      ColorSlot.inputBorderFocused: Color(0xFF1FC8B4),

      ColorSlot.attachmentCard: Color(0xFF0E1516),
      ColorSlot.attachmentCardBorder: Color(0xFF232B2C),
      ColorSlot.attachmentPlaceholder: Color(0xFF182021),
      ColorSlot.attachmentTray: Color(0xFF0C1213),
      ColorSlot.attachmentChip: Color(0xFF1A2223),
      ColorSlot.dropOverlay: Color(0xE6090E0E),
      ColorSlot.dropBorder: Color(0xFF1FC8B4),

      ColorSlot.voiceConnected: Color(0xFF4ADB6E),
      ColorSlot.voiceConnecting: Color(0xFFFFB547),
      ColorSlot.voiceError: Color(0xFFFF5C55),
      ColorSlot.voiceSpeakingRing: Color(0xFF1FC8B4),
      ColorSlot.voiceMutedIcon: Color(0xFFFF5C55),
      ColorSlot.voiceDeafenedIcon: Color(0xFFFF5C55),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFF1E2626),
      ColorSlot.voiceControlBar: Color(0xFF080D0D),
      ColorSlot.voiceControlIcon: Color(0xFF96A7A7),
      ColorSlot.voiceControlIconActive: Color(0xFF1FC8B4),
      ColorSlot.voiceControlDanger: Color(0xFFFF5C55),
      ColorSlot.videoTileBackground: Color(0xFF000000),
      ColorSlot.videoTilePlaceholder: Color(0xFF0C1213),
      ColorSlot.volumeSliderTrack: Color(0xFF283031),
      ColorSlot.volumeSliderActive: Color(0xFF1FC8B4),
    },
    avatarPalette: _avatarRamp,
  );

  /// Black and white with a yellow accent, for the most legible text. Hovers, borders and
  /// selection are drawn much stronger than in the other themes.
  static const highContrast = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFF000000),
      ColorSlot.roomSidebar: Color(0xFF000000),
      ColorSlot.timelineBackground: Color(0xFF000000),
      ColorSlot.elevatedSurface: Color(0xFF1F1F1F),
      ColorSlot.floatingSurface: Color(0xFF000000),
      ColorSlot.scrim: Color(0xCC000000),

      ColorSlot.messageHover: Color(0xFF151515),
      ColorSlot.listItemHover: Color(0xFF282828),
      ColorSlot.listItemSelected: Color(0xFF3D3302),
      ColorSlot.railIdle: Color(0xFF252525),
      ColorSlot.railHover: Color(0xFFFFD60A),

      ColorSlot.textPrimary: Color(0xFFFFFFFF),
      ColorSlot.textHeader: Color(0xFFFFFFFF),
      ColorSlot.textMuted: Color(0xFFC8C8CC),
      ColorSlot.textFaint: Color(0xFF9E9EA4),
      ColorSlot.textLink: Color(0xFF5CE1FF),
      ColorSlot.textOnAccent: Color(0xFF000000),

      ColorSlot.accent: Color(0xFFFFD60A),
      ColorSlot.accentHover: Color(0xFFFFDB29),
      ColorSlot.accentPressed: Color(0xFFDBB600),
      ColorSlot.danger: Color(0xFFFF5C5C),
      ColorSlot.success: Color(0xFF3DE67A),
      ColorSlot.warning: Color(0xFFFF9F0A),

      ColorSlot.mentionBackground: Color(0xFF171301),
      ColorSlot.mentionHoverBackground: Color(0xFF241E01),
      ColorSlot.mentionBar: Color(0xFFFFD60A),
      ColorSlot.unreadBadge: Color(0xFFFF5C5C),
      ColorSlot.unreadBadgeText: Color(0xFFFFFFFF),
      ColorSlot.unreadDot: Color(0xFFFFD60A),

      ColorSlot.divider: Color(0xFF313131),
      ColorSlot.dividerStrong: Color(0xFF000000),
      ColorSlot.scrollbarThumb: Color(0xFF626262),
      ColorSlot.scrollbarTrack: Color(0xFF000000),

      ColorSlot.inputBackground: Color(0xFF121212),
      ColorSlot.inputBackgroundAlt: Color(0xFF000000),
      ColorSlot.inputBorder: Color(0xFF434343),
      ColorSlot.inputBorderFocused: Color(0xFFFFD60A),

      ColorSlot.attachmentCard: Color(0xFF000000),
      ColorSlot.attachmentCardBorder: Color(0xFF373737),
      ColorSlot.attachmentPlaceholder: Color(0xFF181818),
      ColorSlot.attachmentTray: Color(0xFF000000),
      ColorSlot.attachmentChip: Color(0xFF1F1F1F),
      ColorSlot.dropOverlay: Color(0xE6000000),
      ColorSlot.dropBorder: Color(0xFFFFD60A),

      ColorSlot.voiceConnected: Color(0xFF3DE67A),
      ColorSlot.voiceConnecting: Color(0xFFFF9F0A),
      ColorSlot.voiceError: Color(0xFFFF5C5C),
      ColorSlot.voiceSpeakingRing: Color(0xFFFFD60A),
      ColorSlot.voiceMutedIcon: Color(0xFFFF5C5C),
      ColorSlot.voiceDeafenedIcon: Color(0xFFFF5C5C),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFF282828),
      ColorSlot.voiceControlBar: Color(0xFF000000),
      ColorSlot.voiceControlIcon: Color(0xFFD6D6D9),
      ColorSlot.voiceControlIconActive: Color(0xFFFFD60A),
      ColorSlot.voiceControlDanger: Color(0xFFFF5C5C),
      ColorSlot.videoTileBackground: Color(0xFF000000),
      ColorSlot.videoTilePlaceholder: Color(0xFF000000),
      ColorSlot.volumeSliderTrack: Color(0xFF434343),
      ColorSlot.volumeSliderActive: Color(0xFFFFD60A),
    },
    avatarPalette: _avatarRamp,
  );

  /// Cool grey and a blue accent, a light theme without the warm tint of Day Panel.
  static const overcast = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFFDCDEE1),
      ColorSlot.roomSidebar: Color(0xFFE7E9ED),
      ColorSlot.timelineBackground: Color(0xFFF3F5F8),
      ColorSlot.elevatedSurface: Color(0xFFFFFFFF),
      ColorSlot.floatingSurface: Color(0xFFFFFFFF),
      ColorSlot.scrim: Color(0x99000000),

      ColorSlot.messageHover: Color(0xFFEBEDF0),
      ColorSlot.listItemHover: Color(0xFFE4E6E9),
      ColorSlot.listItemSelected: Color(0xFFCDDBF2),
      ColorSlot.railIdle: Color(0xFFCFD1D5),
      ColorSlot.railHover: Color(0xFF1E63D8),

      ColorSlot.textPrimary: Color(0xFF1E232B),
      ColorSlot.textHeader: Color(0xFF0A0D12),
      ColorSlot.textMuted: Color(0xFF535D6C),
      ColorSlot.textFaint: Color(0xFF747D8C),
      ColorSlot.textLink: Color(0xFF0A6A84),
      ColorSlot.textOnAccent: Color(0xFFFFFFFF),

      ColorSlot.accent: Color(0xFF1E63D8),
      ColorSlot.accentHover: Color(0xFF1A57BD),
      ColorSlot.accentPressed: Color(0xFF1851B0),
      ColorSlot.danger: Color(0xFFC42B23),
      ColorSlot.success: Color(0xFF1B7A45),
      ColorSlot.warning: Color(0xFF8F6000),

      ColorSlot.mentionBackground: Color(0xFFDEE6F5),
      ColorSlot.mentionHoverBackground: Color(0xFFD1DEF3),
      ColorSlot.mentionBar: Color(0xFF1E63D8),
      ColorSlot.unreadBadge: Color(0xFFC42B23),
      ColorSlot.unreadBadgeText: Color(0xFFFFFFFF),
      ColorSlot.unreadDot: Color(0xFF1E63D8),

      ColorSlot.divider: Color(0xFFD9DCDF),
      ColorSlot.dividerStrong: Color(0xFFB7BABF),
      ColorSlot.scrollbarThumb: Color(0xFFBEC0C5),
      ColorSlot.scrollbarTrack: Color(0xFFE8EAEE),

      ColorSlot.inputBackground: Color(0xFFFFFFFF),
      ColorSlot.inputBackgroundAlt: Color(0xFFFFFFFF),
      ColorSlot.inputBorder: Color(0xFFC8CBCF),
      ColorSlot.inputBorderFocused: Color(0xFF1E63D8),

      ColorSlot.attachmentCard: Color(0xFFFFFFFF),
      ColorSlot.attachmentCardBorder: Color(0xFFD9DCDF),
      ColorSlot.attachmentPlaceholder: Color(0xFFE7E9ED),
      ColorSlot.attachmentTray: Color(0xFFECEEF1),
      ColorSlot.attachmentChip: Color(0xFFFFFFFF),
      ColorSlot.dropOverlay: Color(0xE6F3F5F8),
      ColorSlot.dropBorder: Color(0xFF1E63D8),

      ColorSlot.voiceConnected: Color(0xFF1B7A45),
      ColorSlot.voiceConnecting: Color(0xFF8F6000),
      ColorSlot.voiceError: Color(0xFFC42B23),
      ColorSlot.voiceSpeakingRing: Color(0xFF1E63D8),
      ColorSlot.voiceMutedIcon: Color(0xFFC42B23),
      ColorSlot.voiceDeafenedIcon: Color(0xFFC42B23),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFFE4E6E9),
      ColorSlot.voiceControlBar: Color(0xFFE7E9ED),
      ColorSlot.voiceControlIcon: Color(0xFF464E5C),
      ColorSlot.voiceControlIconActive: Color(0xFF1E63D8),
      ColorSlot.voiceControlDanger: Color(0xFFC42B23),
      ColorSlot.videoTileBackground: Color(0xFF1A1A1A),
      ColorSlot.videoTilePlaceholder: Color(0xFFDCDEE1),
      ColorSlot.volumeSliderTrack: Color(0xFFC8CBCF),
      ColorSlot.volumeSliderActive: Color(0xFF1E63D8),
    },
    avatarPalette: _avatarRampDay,
  );

  /// Warm paper and a teal accent; softer on the eyes than a white page.
  static const logbook = AppPalette(
    slots: {
      ColorSlot.spaceRail: Color(0xFFDDD6C8),
      ColorSlot.roomSidebar: Color(0xFFE7E0D3),
      ColorSlot.timelineBackground: Color(0xFFF2EBDD),
      ColorSlot.elevatedSurface: Color(0xFFFBF7EE),
      ColorSlot.floatingSurface: Color(0xFFFBF7EE),
      ColorSlot.scrim: Color(0x99000000),

      ColorSlot.messageHover: Color(0xFFEAE4D6),
      ColorSlot.listItemHover: Color(0xFFE4DDD0),
      ColorSlot.listItemSelected: Color(0xFFC9D5CA),
      ColorSlot.railIdle: Color(0xFFD1CABD),
      ColorSlot.railHover: Color(0xFF0E7276),

      ColorSlot.textPrimary: Color(0xFF2F2A22),
      ColorSlot.textHeader: Color(0xFF1A160F),
      ColorSlot.textMuted: Color(0xFF5F5648),
      ColorSlot.textFaint: Color(0xFF847A68),
      ColorSlot.textLink: Color(0xFF1F5E9E),
      ColorSlot.textOnAccent: Color(0xFFFFFFFF),

      ColorSlot.accent: Color(0xFF0E7276),
      ColorSlot.accentHover: Color(0xFF0B585B),
      ColorSlot.accentPressed: Color(0xFF094A4D),
      ColorSlot.danger: Color(0xFFB3261E),
      ColorSlot.success: Color(0xFF29733A),
      ColorSlot.warning: Color(0xFF875E00),

      ColorSlot.mentionBackground: Color(0xFFDBDFD3),
      ColorSlot.mentionHoverBackground: Color(0xFFCED8CD),
      ColorSlot.mentionBar: Color(0xFF0E7276),
      ColorSlot.unreadBadge: Color(0xFFB3261E),
      ColorSlot.unreadBadgeText: Color(0xFFFFFFFF),
      ColorSlot.unreadDot: Color(0xFF0E7276),

      ColorSlot.divider: Color(0xFFDBD4C7),
      ColorSlot.dividerStrong: Color(0xFFBBB5A9),
      ColorSlot.scrollbarThumb: Color(0xFFC1BBAE),
      ColorSlot.scrollbarTrack: Color(0xFFE8E1D4),

      ColorSlot.inputBackground: Color(0xFFFBF7EE),
      ColorSlot.inputBackgroundAlt: Color(0xFFFBF7EE),
      ColorSlot.inputBorder: Color(0xFFCBC4B8),
      ColorSlot.inputBorderFocused: Color(0xFF0E7276),

      ColorSlot.attachmentCard: Color(0xFFFBF7EE),
      ColorSlot.attachmentCardBorder: Color(0xFFDBD4C7),
      ColorSlot.attachmentPlaceholder: Color(0xFFE7E0D3),
      ColorSlot.attachmentTray: Color(0xFFEBE4D6),
      ColorSlot.attachmentChip: Color(0xFFFBF7EE),
      ColorSlot.dropOverlay: Color(0xE6F2EBDD),
      ColorSlot.dropBorder: Color(0xFF0E7276),

      ColorSlot.voiceConnected: Color(0xFF29733A),
      ColorSlot.voiceConnecting: Color(0xFF875E00),
      ColorSlot.voiceError: Color(0xFFB3261E),
      ColorSlot.voiceSpeakingRing: Color(0xFF0E7276),
      ColorSlot.voiceMutedIcon: Color(0xFFB3261E),
      ColorSlot.voiceDeafenedIcon: Color(0xFFB3261E),
      ColorSlot.voiceParticipantRow: Color(0x00000000),
      ColorSlot.voiceParticipantRowHover: Color(0xFFE4DDD0),
      ColorSlot.voiceControlBar: Color(0xFFE7E0D3),
      ColorSlot.voiceControlIcon: Color(0xFF534B3E),
      ColorSlot.voiceControlIconActive: Color(0xFF0E7276),
      ColorSlot.voiceControlDanger: Color(0xFFB3261E),
      ColorSlot.videoTileBackground: Color(0xFF1A1A1A),
      ColorSlot.videoTilePlaceholder: Color(0xFFDDD6C8),
      ColorSlot.volumeSliderTrack: Color(0xFFCBC4B8),
      ColorSlot.volumeSliderActive: Color(0xFF0E7276),
    },
    avatarPalette: _avatarRampDay,
  );

  /// Instrument colours, used for people with no profile picture. Ordered so
  /// that adjacent entries are far apart in hue — two members of the same room
  /// should not both come out orange.
  static const _avatarRamp = [
    Color(0xFFFF7A18),
    Color(0xFF4FC3F7),
    Color(0xFF2ECC71),
    Color(0xFFFFB302),
    Color(0xFFB388FF),
    Color(0xFFFF3B30),
  ];

  static const _avatarRampNight = [
    Color(0xFFC85E10),
    Color(0xFF3B9BC7),
    Color(0xFF229E56),
    Color(0xFFC78A02),
    Color(0xFF8A68C4),
    Color(0xFFC72E26),
  ];

  static const _avatarRampDay = [
    Color(0xFFC2560A),
    Color(0xFF0A6E9E),
    Color(0xFF1B7A42),
    Color(0xFF9A6A00),
    Color(0xFF6A4BB5),
    Color(0xFFC0261D),
  ];

  static const defaultId = 'hardline_dark';

  static const Map<String, AppPalette> byIdMap = {
    'hardline_dark': dark,
    'hardline_night': night,
    'hardline_day': day,
    'hardline_blue_hour': blueHour,
    'hardline_twilight': twilight,
    'hardline_sea_level': seaLevel,
    'hardline_high_contrast': highContrast,
    'hardline_overcast': overcast,
    'hardline_logbook': logbook,
  };

  /// Display names for the appearance pane.
  static const Map<String, String> labels = {
    'hardline_dark': 'Flight Deck',
    'hardline_night': 'Night Ops',
    'hardline_day': 'Day Panel',
    'hardline_blue_hour': 'Blue Hour',
    'hardline_twilight': 'Twilight',
    'hardline_sea_level': 'Sea Level',
    'hardline_high_contrast': 'High Contrast',
    'hardline_overcast': 'Overcast',
    'hardline_logbook': 'Logbook',
  };

  /// Falls back to [dark] so a stale or hand-edited preference id cannot
  /// prevent the app from starting.
  static AppPalette byId(String id) => byIdMap[id] ?? dark;
}

/// The glows of the built-in chat backgrounds. Fixed rather than taken from
/// the palette: they are pictures behind the chat, like a wallpaper, and a
/// dim layer over them keeps any palette's text readable.
abstract final class ChatBackdropColors {
  static const auroraBase = Color(0xFF111116);
  static const auroraViolet = Color(0x8C6E46C8);
  static const auroraTeal = Color(0x80148C87);
  static const auroraOrange = Color(0x40FF7A18);

  static const emberBase = Color(0xFF121012);
  static const emberOrange = Color(0x8CBE5014);
  static const emberPlum = Color(0x738C2864);

  static const dotsBase = Color(0xFF151517);
  static const dot = Color(0x12FFFFFF);

  static const dim = Color(0xFF000000);
}

/// Quick picks in the floating colour editor, next to "Custom…": the
/// common accents, two card greys and the text whites.
abstract final class ColorChips {
  static const all = [
    Color(0xFFFF7A18),
    Color(0xFF0A84FF),
    Color(0xFF30D158),
    Color(0xFFBF5AF2),
    Color(0xFFFF375F),
    Color(0xFFFFD60A),
    Color(0xFF64D2FF),
    Color(0xFF1E1E22),
    Color(0xFF2C2C31),
    Color(0xFFF5F5F7),
    Color(0xFF101820),
    Color(0xFFFFFFFF),
  ];
}

/// One colour per file type, as in VS Code's file icons: fixed in every
/// theme so a type is recognised by its colour; light themes darken them.
abstract final class FileTypeColors {
  static const image = Color(0xFFA074C4);
  static const vector = Color(0xFFFFB13B);
  static const video = Color(0xFFE0566B);
  static const audio = Color(0xFF4EC9B0);
  static const pdf = Color(0xFFE5534B);
  static const archive = Color(0xFFD4A72C);
  static const text = Color(0xFFB8B8BF);
  static const log = Color(0xFF9DA5B4);
  static const markdown = Color(0xFF519ABA);
  static const json = Color(0xFFCBCB41);
  static const yaml = Color(0xFFA074C4);
  static const config = Color(0xFF8A8A92);
  static const html = Color(0xFFE37933);
  static const css = Color(0xFF42A5F5);
  static const javascript = Color(0xFFCBCB41);
  static const typescript = Color(0xFF3178C6);
  static const dart = Color(0xFF40C4FF);
  static const python = Color(0xFF4B8BBE);
  static const rust = Color(0xFFDEA584);
  static const go = Color(0xFF00ADD8);
  static const c = Color(0xFFA8B9CC);
  static const java = Color(0xFFE76F00);
  static const shell = Color(0xFF8DC149);
  static const powershell = Color(0xFF5391FE);
  static const nix = Color(0xFF7EBAE4);
  static const lockfile = Color(0xFF8A8A92);
  static const windowsProgram = Color(0xFF00A4EF);
  static const installer = Color(0xFF7CB342);
  static const macApp = Color(0xFFB0B7C3);
  static const executable = Color(0xFFF2C94C);
  static const diskImage = Color(0xFFC0C0C8);
  static const linuxPackage = Color(0xFFC9A26B);
  static const android = Color(0xFF3DDC84);
  static const word = Color(0xFF2B7CD3);
  static const sheet = Color(0xFF21A366);
  static const slides = Color(0xFFD35230);
  static const tableData = Color(0xFF89D185);
  static const database = Color(0xFF44A0D0);
  static const font = Color(0xFFF48FB1);
  static const git = Color(0xFFF14E32);
  static const key = Color(0xFFE5C07B);
  static const calendar = Color(0xFFE06C75);
  static const fallback = Color(0xFF8A8A92);
}

/// Colours preview templates may name that no palette slot covers. Fixed,
/// like the file-type colours: “merged” is purple on every theme.
abstract final class PreviewTemplateColors {
  static const purple = Color(0xFFBF7AF0);
  static const blue = Color(0xFF64A8FF);
}
