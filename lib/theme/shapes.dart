// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'theme_shape.dart';

/// The shapes widgets draw with, attached to [ThemeData.extensions] and read
/// through `context.shapes`.
///
/// Built from the active theme's [ThemeShape]. A widget never works out a
/// corner itself: it asks this.
@immutable
class AppShapes extends ThemeExtension<AppShapes> {
  const AppShapes({
    required this.cornerStyle,
    required this.cardRadius,
    required this.rowRadius,
    required this.avatarShape,
    required this.cardBackground,
    required this.callBackground,
    required this.translucency,
  });

  /// The shapes for [shape].
  factory AppShapes.from(ThemeShape shape) => AppShapes(
    cornerStyle: shape.cornerStyle,
    cardRadius: shape.cardRadius,
    // Rows inside a card follow the card, at a little under half its radius,
    // so a "very round" card does not hold square rows and a square card
    // does not hold pills.
    rowRadius: (shape.cardRadius * 0.45).clamp(2, 12).toDouble(),
    avatarShape: shape.avatarShape,
    cardBackground: shape.cardBackground,
    callBackground: shape.callBackground,
    translucency: shape.translucency,
  );

  final CornerStyle cornerStyle;
  final double cardRadius;
  final double rowRadius;
  final AvatarShape avatarShape;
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
  OutlinedBorder avatar(double size) {
    return switch (avatarShape) {
      AvatarShape.round => const CircleBorder(),
      // Well under half: at half the size a superellipse is a plain circle.
      AvatarShape.squircle => SquircleBorder(
        borderRadius: BorderRadius.circular(size * 0.32),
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
    CornerStyle? cornerStyle,
    double? cardRadius,
    double? rowRadius,
    AvatarShape? avatarShape,
    CardBackground? cardBackground,
    CallCardBackground? callBackground,
    double? translucency,
  }) => AppShapes(
    cornerStyle: cornerStyle ?? this.cornerStyle,
    cardRadius: cardRadius ?? this.cardRadius,
    rowRadius: rowRadius ?? this.rowRadius,
    avatarShape: avatarShape ?? this.avatarShape,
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
          cornerStyle == other.cornerStyle &&
          cardRadius == other.cardRadius &&
          rowRadius == other.rowRadius &&
          avatarShape == other.avatarShape &&
          cardBackground == other.cardBackground &&
          callBackground == other.callBackground &&
          translucency == other.translucency;

  @override
  int get hashCode => Object.hash(
    cornerStyle,
    cardRadius,
    rowRadius,
    avatarShape,
    cardBackground,
    callBackground,
    translucency,
  );
}

/// A squircle that is one on every platform.
///
/// Asked to draw a superellipse, Skia, which Flutter uses on Windows, draws a
/// rounded rectangle instead. This one is drawn as a path, which Skia follows,
/// so it looks like the pictures that are clipped to the same outline.
class SquircleBorder extends RoundedSuperellipseBorder {
  const SquircleBorder({super.side, super.borderRadius});

  @override
  bool get preferPaintInterior => false;

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none) return;
    final middle = borderRadius
        .resolve(textDirection)
        .toRSuperellipse(rect)
        .inflate((side.strokeOutset - side.strokeInset) / 2);
    canvas.drawPath(Path()..addRSuperellipse(middle), side.toPaint());
  }

  @override
  SquircleBorder copyWith({
    BorderSide? side,
    BorderRadiusGeometry? borderRadius,
  }) => SquircleBorder(
    side: side ?? this.side,
    borderRadius: borderRadius ?? this.borderRadius,
  );

  @override
  ShapeBorder scale(double t) =>
      SquircleBorder(side: side.scale(t), borderRadius: borderRadius * t);

  // The steps of an animation are squircles too, or the corners would jump
  // at its start and end.
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is SquircleBorder ? _lerp(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is SquircleBorder ? _lerp(this, b, t) : super.lerpTo(b, t);

  static SquircleBorder _lerp(SquircleBorder a, SquircleBorder b, double t) =>
      SquircleBorder(
        side: BorderSide.lerp(a.side, b.side, t),
        borderRadius: BorderRadiusGeometry.lerp(
          a.borderRadius,
          b.borderRadius,
          t,
        ),
      );
}
