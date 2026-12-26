// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../../theme/theme_shape.dart';
import '../../phone/phone_layout.dart';
import 'shell_prefs.dart';

/// Space around the cards and between them.
const kCardMargin = 12.0;

/// A card floating over the base plate: the dock, the room card, the side
/// card.
///
/// Its fill follows the theme's card background: real blur behind a
/// translucent surface, translucency alone, or a solid surface. On a phone,
/// blur is only used where [ShellPrefs.phoneBlur] asks for it. Corners,
/// colours and translucency all come from the theme, so a duplicated theme can
/// change every card at once.
class FloatingCard extends ConsumerWidget {
  const FloatingCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.inCall = false,
    this.radius,
    this.plainBehind = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  /// Whether a call view is up, which may ask for a cheaper background.
  final bool inCall;

  /// Overrides the theme's card radius.
  final double? radius;

  /// Whether nothing but a flat colour or a soft gradient is ever behind the
  /// card. Blurring that changes nothing one can see, so it is left out: in a
  /// browser on a phone it is among the most expensive things to draw.
  final bool plainBehind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    var background = shapes.backgroundFor(inCall: inCall);
    // Blurred by the theme, but left out on this phone.
    var unblurred = false;
    if (background == CardBackground.blur) {
      if (plainBehind) {
        background = CardBackground.translucent;
      } else if (isPhoneLayout(context) &&
          !ref.watch(shellPrefsProvider.select((prefs) => prefs.phoneBlur))) {
        // Opaque rather than translucent: messages passing behind the title
        // would show through it.
        background = CardBackground.solid;
        unblurred = true;
      }
    }

    var surface = colors.cardSurface;
    // A theme's card colour can be see-through by itself.
    if (unblurred) {
      surface = Color.alphaBlend(
        surface,
        colors.timelineBackground.withValues(alpha: 1),
      );
    }
    final fill = background == CardBackground.solid
        ? surface
        : surface.withValues(alpha: surface.a * (1 - shapes.translucency));

    final outline = shapes.rounded(radius);
    final bordered = shapes.rounded(
      radius,
      BorderSide(color: colors.cardBorder),
    );

    return DecoratedBox(
      // Always with circular corners: at this blur nobody can tell them from
      // a squircle's, and the renderer has a fast path for their shadow, where
      // any other outline is blurred anew in every frame.
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius ?? shapes.cardRadius),
        boxShadow: [
          BoxShadow(
            color: colors.scrim.withValues(alpha: 0.28),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: outline),
        // Always in the tree, so that the card's contents keep their state
        // when the blur comes or goes, as on turning the phone. Switched off,
        // it costs nothing.
        child: BackdropFilter(
          enabled: background == CardBackground.blur,
          filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: DecoratedBox(
            decoration: ShapeDecoration(color: fill, shape: bordered),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Where the row at [context] is, as wide as the floating card it sits in: a
/// card opened beside this is clear of the list and level with the row.
///
/// Null while the row is not on screen, or not in a floating card.
Rect? rowInFloatingCard(BuildContext context) {
  final row = context.findRenderObject();
  if (row is! RenderBox || !row.hasSize) return null;
  RenderBox? card;
  context.visitAncestorElements((element) {
    if (element.widget is! FloatingCard) return true;
    card = element.findRenderObject() as RenderBox?;
    return false;
  });
  final box = card;
  if (box == null || !box.hasSize) return null;
  final cardRect = box.localToGlobal(Offset.zero) & box.size;
  final rowRect = row.localToGlobal(Offset.zero) & row.size;
  return Rect.fromLTRB(
    cardRect.left,
    rowRect.top,
    cardRect.right,
    rowRect.bottom,
  );
}

/// The small caps title at the top of a card section ("Rooms", "Live now").
class CardSectionTitle extends StatelessWidget {
  const CardSectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text.toUpperCase(),
              style: context.text.timestamp.copyWith(
                fontSize: context.text.sized(11),
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
