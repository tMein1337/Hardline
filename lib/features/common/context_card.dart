// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../theme/theme_context.dart';
import '../phone/phone_layout.dart';
import '../phone/phone_sheet.dart';
import 'hoverable.dart';
import '../../l10n/l10n.dart';
import 'emoji_text.dart';

/// Where the pointer last went down, anywhere in the app.
///
/// Context cards open at the mouse. The rows that open them only know "I was
/// right-clicked", and threading a position through every one of them would
/// touch every row in the app; the global pointer route already sees every
/// press first.
abstract final class PointerTracker {
  static Offset? _last;
  static bool _tracking = false;

  /// The last place a pointer went down, in global coordinates.
  static Offset? get lastDown => _last;

  /// Starts listening. Safe to call any number of times.
  static void ensure() {
    if (_tracking) return;
    _tracking = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
      if (event is PointerDownEvent) _last = event.position;
    });
  }
}

/// One line of a context card.
@immutable
class CardAction {
  const CardAction({
    required this.label,
    required this.onTap,
    this.icon,
    this.detail,
    this.shortcut,
    this.danger = false,
    this.checked,
    this.opensMenu = false,
    this.key,
  });

  final String label;
  final IconData? icon;

  /// A second, quieter line under the label.
  final String? detail;

  /// Shown faintly on the right ("Ctrl+K").
  final String? shortcut;

  /// Leaving, removing, ignoring: drawn red on hover.
  final bool danger;

  /// Set for the options of a choice: the current one gets a tick on the
  /// right and the keyboard's focus, and the arrow keys move on from there.
  final bool? checked;

  /// Leads to a further card beside this one, which stays open: an arrow
  /// says so.
  final bool opensMenu;
  final VoidCallback onTap;
  final Key? key;
}

/// A thin rule between groups of actions.
const CardAction kContextDivider = CardAction(label: '', onTap: _noop);

void _noop() {}

/// Opens a card at the mouse (or at [at]) and closes it on a click outside,
/// Escape, or once an action has run.
///
/// The card is laid over everything, rounded in the theme's corner style, and
/// kept inside the window: near the right or bottom edge it opens to the left
/// or upwards instead of being cut off.
///
/// With [beside] it opens next to that area instead, level with its top, and
/// slides up as far as it has to.
Future<T?> showContextCard<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  Offset? at,
  double width = 240,
  bool above = false,
  Rect? beside,
}) {
  // A phone has no pointer to open at: the card is a sheet from the bottom.
  if (isPhoneLayout(context)) {
    return showPhoneSheet<T>(context, builder: builder);
  }
  PointerTracker.ensure();
  final box = context.findRenderObject() as RenderBox?;
  final anchor =
      at ??
      beside?.topRight ??
      (above && box != null && box.hasSize
          ? box.localToGlobal(Offset.zero)
          : null) ??
      PointerTracker.lastDown ??
      (box != null && box.hasSize
          ? box.localToGlobal(box.size.center(Offset.zero))
          : Offset.zero);

  final origin = rootOverlayOrigin(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: l10n.close,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (dialogContext, _, _) => _Placed(
      anchor: anchor - origin,
      width: width,
      above: above,
      beside: beside?.shift(-origin),
      child: builder(dialogContext),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween(begin: 0.96, end: 1.0).animate(curved),
          alignment: above ? Alignment.bottomLeft : Alignment.topLeft,
          child: child,
        ),
      );
    },
  );
}

/// Where the root navigator's overlay starts on screen, in global
/// coordinates.
///
/// Not always the corner of the window: in the browser the app is moved in
/// from the screen's edges, clear of a notch or the status bar
/// (`BrowserSafeArea`). A card placed in the overlay by a global position has
/// to take this off first.
Offset rootOverlayOrigin(BuildContext context) {
  final overlay = Navigator.maybeOf(context, rootNavigator: true)?.overlay;
  final box = overlay?.context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return Offset.zero;
  return box.localToGlobal(Offset.zero);
}

class _Placed extends StatelessWidget {
  const _Placed({
    required this.anchor,
    required this.width,
    required this.above,
    required this.beside,
    required this.child,
  });

  final Offset anchor;
  final double width;
  final bool above;
  final Rect? beside;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomSingleChildLayout(
      delegate: _PlaceDelegate(
        anchor: anchor,
        width: width,
        above: above,
        beside: beside,
      ),
      child: child,
    );
  }
}

class _PlaceDelegate extends SingleChildLayoutDelegate {
  _PlaceDelegate({
    required this.anchor,
    required this.width,
    this.above = false,
    this.beside,
  });

  final Offset anchor;
  final double width;

  /// Opens upwards from [anchor], the top-left corner of the button that
  /// opened it: for buttons at the bottom of the window, like the composer's.
  final bool above;

  /// Opens next to this area, on the right where there is room.
  final Rect? beside;

  static const _margin = 8.0;

  /// Between [beside] and the card, the same as between the floating cards.
  static const _besideGap = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: (constraints.maxHeight - 2 * _margin).clamp(
          0,
          double.infinity,
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = anchor.dx;
    var y = above ? anchor.dy - child.height - _margin : anchor.dy;
    // Flip rather than slide where there is room on the other side, so the
    // card stays next to the pointer.
    if (beside case final area?) {
      x = area.right + _besideGap;
      if (x + child.width > size.width - _margin) {
        x = area.left - _besideGap - child.width;
      }
    } else if (x + child.width > size.width - _margin) {
      x = anchor.dx - child.width;
    }
    if (!above && beside == null && y + child.height > size.height - _margin) {
      y = anchor.dy - child.height;
    }
    return Offset(
      x.clamp(
        _margin,
        (size.width - child.width - _margin).clamp(_margin, double.infinity),
      ),
      y.clamp(
        _margin,
        (size.height - child.height - _margin).clamp(_margin, double.infinity),
      ),
    );
  }

  @override
  bool shouldRelayout(_PlaceDelegate old) =>
      old.anchor != anchor ||
      old.width != width ||
      old.above != above ||
      old.beside != beside;
}

/// The surface of a context card: the theme's menu colour, blurred behind,
/// with its border and shadow.
class ContextCardSurface extends StatelessWidget {
  const ContextCardSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(6),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    // In a phone's sheet, the sheet is the surface.
    if (PhoneSheetScope.inSheet(context)) {
      return Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          child: child,
        ),
      );
    }
    final colors = context.colors;
    final shapes = context.shapes;
    final radius = (shapes.cardRadius * 0.8).clamp(4.0, 22.0).toDouble();
    final outline = shapes.rounded(radius);

    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: outline,
          shadows: [
            BoxShadow(
              color: colors.scrim.withValues(alpha: 0.4),
              blurRadius: 40,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: outline),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: colors.menuSurface.withValues(
                  alpha: colors.menuSurface.a * 0.94,
                ),
                shape: shapes.rounded(
                  radius,
                  BorderSide(color: colors.cardBorder),
                ),
              ),
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// A menu: optional [header], then [actions] with dividers between groups,
/// then [footer].
class ContextMenuCard extends StatelessWidget {
  const ContextMenuCard({
    super.key,
    this.header,
    required this.actions,
    this.footer,
  });

  final Widget? header;
  final List<CardAction> actions;

  /// Below the actions, for a part that follows the room by itself.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return ContextCardSurface(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?header,
            for (final action in actions)
              if (identical(action, kContextDivider))
                const ContextDivider()
              else
                ContextMenuRow(action: action),
            ?footer,
          ],
        ),
      ),
    );
  }
}

class ContextDivider extends StatelessWidget {
  const ContextDivider({super.key});

  @override
  Widget build(BuildContext context) => Container(
    height: 1,
    margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    color: context.colors.divider,
  );
}

/// One action. The hover fill is the menu highlight (the accent, unless the
/// theme sets its own) with the text in the colour made for it, so a
/// highlighted row never loses contrast; a dangerous action turns red.
class ContextMenuRow extends StatelessWidget {
  const ContextMenuRow({super.key, required this.action});

  final CardAction action;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final radius = (shapes.cardRadius * 0.5).clamp(3.0, 12.0).toDouble();
    final phone = isPhoneLayout(context);

    return Hoverable(
      key: action.key,
      focusable: action.checked != null,
      autofocus: (action.checked ?? false) && !phone,
      hoverFocuses: action.checked != null && !phone,
      onTap: () {
        if (!action.opensMenu) Navigator.of(context).pop();
        action.onTap();
      },
      builder: (context, hovered) {
        final fill = hovered
            ? (action.danger ? colors.danger : colors.menuHighlight)
            : null;
        final fg = hovered
            ? colors.textOnAccent
            : action.danger
            ? colors.danger
            : colors.textPrimary;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: action.detail == null
              ? (phone ? 48 : 32)
              : (phone ? 24 : 8) + context.text.sized(38),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: ShapeDecoration(
            color: fill,
            shape: shapes.rounded(radius),
          ),
          child: Row(
            children: [
              if (action.icon case final icon?) ...[
                Icon(icon, size: phone ? 20 : 16, color: fg),
                SizedBox(width: phone ? 14 : 10),
              ],
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    EmojiText(
                      action.label,
                      style: context.text.messageBody.copyWith(color: fg),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (action.detail case final detail?)
                      EmojiText(
                        detail,
                        style: context.text.timestamp.copyWith(
                          color: hovered ? fg : colors.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (action.shortcut case final keys?)
                Text(
                  keys,
                  style: context.text.timestamp.copyWith(
                    color: fg.withValues(alpha: 0.6),
                  ),
                ),
              if (action.opensMenu)
                Icon(Icons.chevron_right, size: phone ? 20 : 16, color: fg),
              if (action.checked ?? false)
                Icon(Icons.check, size: phone ? 20 : 16, color: fg),
            ],
          ),
        );
      },
    );
  }
}
