// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import '../phone/phone_layout.dart';

/// How soon a second click must follow the first to make a double click:
/// what Windows and macOS allow by default. Flutter's own
/// [kDoubleTapTimeout] is 300 ms, which misses an unhurried double click.
const kDoubleClickWindow = Duration(milliseconds: 500);

/// Rebuilds its child with the current hover state.
///
/// The interface leans heavily on hover — row backgrounds, revealed timestamps,
/// morphing rail icons. Material's own hover handling is disabled in
/// `theme_builder.dart` (no ripples, transparent hover color) so those effects
/// are drawn explicitly instead, via this widget.
class Hoverable extends StatefulWidget {
  const Hoverable({
    super.key,
    required this.builder,
    this.onTap,
    this.onSecondaryTap,
    this.onDoubleTap,
    this.cursor = SystemMouseCursors.click,
    this.focusable = false,
    this.autofocus = false,
    this.hoverFocuses = false,
    this.held = false,
  });

  final Widget Function(BuildContext context, bool isHovered) builder;
  final VoidCallback? onTap;

  /// Right-click. Every row that shows a person or a room is a place somebody
  /// will try this, so it lives here rather than being re-plumbed per widget.
  final VoidCallback? onSecondaryTap;

  /// Double-click, on top of [onTap]: the first click acts at once and never
  /// waits, and a second one within [kDoubleClickWindow] calls this instead
  /// of [onTap] again.
  ///
  /// Not `GestureDetector.onDoubleTap`, which holds every single tap back
  /// until it knows that no second one follows.
  final VoidCallback? onDoubleTap;

  final MouseCursor cursor;

  /// Reachable with Tab, Enter and Space pressing it like [onTap]. The
  /// builder then also gets true while the keyboard focus is on it or on
  /// anything inside it, so that what hover reveals is there for the
  /// keyboard too.
  final bool focusable;

  /// With [focusable]: takes the focus when it first appears.
  final bool autofocus;

  /// With [focusable]: the pointer brings the focus along, and the builder
  /// gets the focus alone. For the rows of a menu, where the mouse and the
  /// arrow keys move one and the same highlight.
  final bool hoverFocuses;

  /// Drawn as hovered whatever the pointer does: for a row while something
  /// that belongs to it is open.
  final bool held;

  @override
  State<Hoverable> createState() => _HoverableState();
}

class _HoverableState extends State<Hoverable> {
  bool _hovered = false;
  bool _focused = false;
  final _node = FocusNode();

  /// Runs while a second click would make a double click.
  Timer? _doubleClick;

  @override
  void dispose() {
    _doubleClick?.cancel();
    _node.dispose();
    super.dispose();
  }

  bool get _hasGesture =>
      widget.onTap != null ||
      widget.onSecondaryTap != null ||
      widget.onDoubleTap != null;

  void _onTap() {
    final onDoubleTap = widget.onDoubleTap;
    final second = _doubleClick?.isActive ?? false;
    _doubleClick?.cancel();
    _doubleClick = null;
    if (second && onDoubleTap != null) return onDoubleTap();
    if (onDoubleTap != null) _doubleClick = Timer(kDoubleClickWindow, () {});
    widget.onTap?.call();
  }

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }

  void _setFocused(bool value) {
    if (_focused == value) return;
    setState(() => _focused = value);
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(
      context,
      widget.held || _focused || (_hovered && !widget.hoverFocuses),
    );
    final region = _region(child);
    if (!widget.focusable) return region;
    final onTap = widget.onTap;
    return Focus(
      // Only to hear focus anywhere inside; the detector takes it.
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _setFocused,
      child: FocusableActionDetector(
        focusNode: _node,
        autofocus: widget.autofocus,
        actions: {
          if (onTap != null)
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onTap();
                return null;
              },
            ),
          // What Enter means in a browser.
          if (onTap != null)
            ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
              onInvoke: (_) {
                onTap();
                return null;
              },
            ),
        },
        child: region,
      ),
    );
  }

  Widget _region(Widget child) {
    return MouseRegion(
      cursor: widget.cursor,
      onEnter: (_) => _setHovered(true),
      // Not on entering: that also happens when the arrow keys scroll a row
      // under a mouse that lies still.
      onHover: widget.hoverFocuses ? (_) => _node.requestFocus() : null,
      onExit: (_) => _setHovered(false),
      child: _hasGesture
          ? GestureDetector(
              onTap: widget.onDoubleTap == null ? widget.onTap : _onTap,
              onSecondaryTap: widget.onSecondaryTap,
              // A phone has no right button: holding the row down does what
              // a right-click does on the desktop.
              onLongPress: isPhoneLayout(context)
                  ? widget.onSecondaryTap
                  : null,
              behavior: HitTestBehavior.opaque,
              child: child,
            )
          : child,
    );
  }
}
