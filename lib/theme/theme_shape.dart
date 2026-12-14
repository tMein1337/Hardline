// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import '../l10n/l10n.dart';

/// How the corners of cards, menus and buttons are drawn.
enum CornerStyle {
  /// Continuous corners (a superellipse), the default. The curve eases into
  /// the straight edge instead of meeting it at a kink, which is what keeps a
  /// large radius from looking like a pill.
  squircle,

  /// Plain circular arcs, as every Flutter app draws by default.
  circular,
}

/// The outline of a person's or room's avatar in the floating layouts.
enum AvatarShape { round, squircle, roundedSquare }

/// What a floating card does with whatever is behind it.
///
/// One setting rather than a separate performance switch: each step is cheaper
/// to draw than the one before it, and the settings screen says so.
enum CardBackground {
  /// Blurs what is behind the card on every frame. Looks best, costs the most.
  blur,

  /// Lets the background show through without blurring it.
  translucent,

  /// Opaque.
  solid,
}

/// What the cards do while a call view or the overlay is up, where the
/// renderer is already busy with video.
enum CallCardBackground {
  /// Whatever [CardBackground] says.
  noChange,

  /// Drop the blur but keep the cards see-through.
  translucent,

  /// Opaque.
  solid,
}

/// The shape settings a theme carries next to its colours.
///
/// Part of the theme on purpose: a theme file shares the whole look, not just
/// the palette, and a built-in theme's shape is as fixed as its colours. To
/// change either, duplicate the theme.
@immutable
class ThemeShape {
  const ThemeShape({
    this.cornerStyle = CornerStyle.squircle,
    this.cardRadius = kDefaultCardRadius,
    this.avatarShape = AvatarShape.round,
    this.cardBackground = CardBackground.blur,
    this.callBackground = CallCardBackground.noChange,
    this.translucency = kDefaultTranslucency,
  });

  /// What every built-in theme uses, and what a theme saved before shapes
  /// existed is read as.
  static const standard = ThemeShape();

  final CornerStyle cornerStyle;

  /// Corner radius of a floating card, in logical pixels. Rows, buttons and
  /// menus take their radii from this one so the whole surface stays in
  /// proportion.
  final double cardRadius;

  final AvatarShape avatarShape;
  final CardBackground cardBackground;
  final CallCardBackground callBackground;

  /// How much of the background shows through a card that is not solid, from
  /// 0 (opaque) to [kMaxTranslucency].
  final double translucency;

  /// The background actually in force, given whether a call view or the
  /// overlay is up.
  CardBackground effectiveBackground({required bool inCall}) {
    if (!inCall) return cardBackground;
    return switch (callBackground) {
      CallCardBackground.noChange => cardBackground,
      // Never *more* expensive than the everyday setting: someone who chose
      // solid cards does not get translucent ones because a call started.
      CallCardBackground.translucent =>
        cardBackground == CardBackground.solid
            ? CardBackground.solid
            : CardBackground.translucent,
      CallCardBackground.solid => CardBackground.solid,
    };
  }

  ThemeShape copyWith({
    CornerStyle? cornerStyle,
    double? cardRadius,
    AvatarShape? avatarShape,
    CardBackground? cardBackground,
    CallCardBackground? callBackground,
    double? translucency,
  }) => ThemeShape(
    cornerStyle: cornerStyle ?? this.cornerStyle,
    cardRadius: (cardRadius ?? this.cardRadius).clamp(
      kMinCardRadius,
      kMaxCardRadius,
    ),
    avatarShape: avatarShape ?? this.avatarShape,
    cardBackground: cardBackground ?? this.cardBackground,
    callBackground: callBackground ?? this.callBackground,
    translucency: (translucency ?? this.translucency).clamp(
      0.0,
      kMaxTranslucency,
    ),
  );

  /// The JSON written to the library and to theme files. Enum values are
  /// written by name so a hand-edited file reads as English.
  Map<String, Object?> toJson() => {
    'corners': cornerStyle.name,
    'cardRadius': cardRadius,
    'avatars': avatarShape.name,
    'cardBackground': cardBackground.name,
    'callBackground': callBackground.name,
    'translucency': translucency,
  };

  /// Tolerant like the rest of the theme format: anything missing or
  /// unreadable takes the default, and unknown keys are ignored, so a file
  /// from a newer build still opens.
  static ThemeShape fromJson(Object? json) {
    if (json is! Map) return standard;

    T pick<T extends Enum>(List<T> values, Object? raw, T fallback) =>
        values.where((v) => v.name == raw).firstOrNull ?? fallback;

    final radius = json['cardRadius'];
    final translucency = json['translucency'];

    return ThemeShape(
      cornerStyle: pick(
        CornerStyle.values,
        json['corners'],
        standard.cornerStyle,
      ),
      cardRadius: radius is num
          ? radius.toDouble().clamp(kMinCardRadius, kMaxCardRadius)
          : standard.cardRadius,
      avatarShape: pick(
        AvatarShape.values,
        json['avatars'],
        standard.avatarShape,
      ),
      cardBackground: pick(
        CardBackground.values,
        json['cardBackground'],
        standard.cardBackground,
      ),
      callBackground: pick(
        CallCardBackground.values,
        json['callBackground'],
        standard.callBackground,
      ),
      translucency: translucency is num
          ? translucency.toDouble().clamp(0.0, kMaxTranslucency)
          : standard.translucency,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ThemeShape &&
          cornerStyle == other.cornerStyle &&
          cardRadius == other.cardRadius &&
          avatarShape == other.avatarShape &&
          cardBackground == other.cardBackground &&
          callBackground == other.callBackground &&
          translucency == other.translucency;

  @override
  int get hashCode => Object.hash(
    cornerStyle,
    cardRadius,
    avatarShape,
    cardBackground,
    callBackground,
    translucency,
  );
}

const kDefaultCardRadius = 18.0;
const kMinCardRadius = 0.0;
const kMaxCardRadius = 28.0;

/// The presets offered next to the radius slider.
Map<String, double> get kCardRadiusPresets => <String, double>{
  l10n.square: 4,
  l10n.soft: 12,
  l10n.round: 18,
  l10n.veryRound: 26,
};

const kDefaultTranslucency = 0.28;

/// Past this, text on a card over a busy background stops being readable.
const kMaxTranslucency = 0.6;
