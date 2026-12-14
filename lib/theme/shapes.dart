// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'metrics.dart';
import 'theme_shape.dart';

/// The shapes widgets draw with, attached to [ThemeData.extensions] and read
/// through `context.shapes`.
///
/// Built from the active theme's [ThemeShape] in the floating layouts, and
/// from the fixed metrics in the legacy one, which keeps its square-cornered
/// look whatever the theme says. A widget never asks which layout it is in to
/// pick a corner: it asks this.
@immutable
class AppShapes extends ThemeExtension<AppShapes> {
  const AppShapes({
    required this.floating,
    required this.cornerStyle,
    required this.cardRadius,
    required this.rowRadius,
    required this.avatarShape,
    required this.legacyAvatarRadius,
    required this.cardBackground,
    required this.callBackground,
    required this.translucency,
  });

  /// The shapes for [shape] in a floating layout, or the legacy ones.
  factory AppShapes.from(
    ThemeShape shape, {
    required bool floating,
    required AppMetrics metrics,
  }) => AppShapes(
    floating: floating,
    cornerStyle: floating ? shape.cornerStyle : CornerStyle.circular,
    cardRadius: floating ? shape.cardRadius : metrics.rowRadius,
    // Rows inside a card follow the card, at a little under half its radius,
    // so a "very round" card does not hold square rows and a square card
    // does not hold pills.
    rowRadius: floating ? (shape.cardRadius * 0.45).clamp(2, 12) : 2,
    avatarShape: shape.avatarShape,
    legacyAvatarRadius: metrics.avatarRadius,
    cardBackground: floating ? shape.cardBackground : CardBackground.solid,
    callBackground: shape.callBackground,
    translucency: shape.translucency,
  );

  /// Whether a floating layout is in use. False in the legacy columns.
  final bool floating;

  final CornerStyle cornerStyle;
  final double cardRadius;
  final double rowRadius;
  final AvatarShape avatarShape;
  final double legacyAvatarRadius;
  final CardBackground cardBackground;
  final CallCardBackground callBackground;
  final double translucency;

  /// The outline of a card, menu or anything else with [radius] corners
  /// (default: [cardRadius]), in the theme's corner style.
  OutlinedBorder rounded([double? radius, BorderSide side = BorderSide.none]) {
    final corners = BorderRadius.circular(radius ?? cardRadius);
    return switch (cornerStyle) {
      CornerStyle.squircle => RoundedSuperellipseBorder(
        borderRadius: corners,
        side: side,
      ),
      CornerStyle.circular => RoundedRectangleBorder(
        borderRadius: corners,
        side: side,
      ),
    };
  }

  /// The outline of a list row or button inside a card.
  OutlinedBorder row([BorderSide side = BorderSide.none]) =>
      rounded(rowRadius, side);

  /// The outline of an avatar [size] pixels across.
  ///
  /// The legacy layout keeps its rounded squares; the avatar setting is part
  /// of the floating look.
  OutlinedBorder avatar(double size) {
    if (!floating) {
      return RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(legacyAvatarRadius),
      );
    }
    return switch (avatarShape) {
      AvatarShape.round => const CircleBorder(),
      AvatarShape.squircle => RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(size / 2),
      ),
      AvatarShape.roundedSquare => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(size * 0.2),
      ),
    };
  }

  /// The card background in force, given whether a call view or the overlay
  /// is up. See [ThemeShape.effectiveBackground].
  CardBackground backgroundFor({required bool inCall}) => ThemeShape(
    cardBackground: cardBackground,
    callBackground: callBackground,
  ).effectiveBackground(inCall: inCall);

  @override
  AppShapes copyWith({
    bool? floating,
    CornerStyle? cornerStyle,
    double? cardRadius,
    double? rowRadius,
    AvatarShape? avatarShape,
    double? legacyAvatarRadius,
    CardBackground? cardBackground,
    CallCardBackground? callBackground,
    double? translucency,
  }) => AppShapes(
    floating: floating ?? this.floating,
    cornerStyle: cornerStyle ?? this.cornerStyle,
    cardRadius: cardRadius ?? this.cardRadius,
    rowRadius: rowRadius ?? this.rowRadius,
    avatarShape: avatarShape ?? this.avatarShape,
    legacyAvatarRadius: legacyAvatarRadius ?? this.legacyAvatarRadius,
    cardBackground: cardBackground ?? this.cardBackground,
    callBackground: callBackground ?? this.callBackground,
    translucency: translucency ?? this.translucency,
  );

  /// Radii and translucency ease; the discrete choices switch at the halfway
  /// point, which is what a theme change mid-animation would show anyway.
  @override
  AppShapes lerp(covariant AppShapes? other, double t) {
    if (other == null) return this;
    final near = t < 0.5 ? this : other;
    return near.copyWith(
      cardRadius: lerpDouble(cardRadius, other.cardRadius, t),
      rowRadius: lerpDouble(rowRadius, other.rowRadius, t),
      translucency: lerpDouble(translucency, other.translucency, t),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppShapes &&
          floating == other.floating &&
          cornerStyle == other.cornerStyle &&
          cardRadius == other.cardRadius &&
          rowRadius == other.rowRadius &&
          avatarShape == other.avatarShape &&
          legacyAvatarRadius == other.legacyAvatarRadius &&
          cardBackground == other.cardBackground &&
          callBackground == other.callBackground &&
          translucency == other.translucency;

  @override
  int get hashCode => Object.hash(
    floating,
    cornerStyle,
    cardRadius,
    rowRadius,
    avatarShape,
    legacyAvatarRadius,
    cardBackground,
    callBackground,
    translucency,
  );
}
