// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/theme_context.dart';
import 'emoji_text.dart';

/// The widest a notice gets before its text wraps.
const kNoticeMaxWidth = 480.0;

/// Between the notice and what it hangs below, or the window's edge.
const kNoticeGap = 12.0;

enum NoticeKind {
  /// Something worked: "Link copied".
  done,

  /// Nothing went wrong, but nothing happened either.
  info,

  /// Something did not work.
  failed,
}

/// Short messages about what just happened, as a small card at the top of the
/// conversation, below its header, where it covers neither the composer nor
/// the newest messages. Used in place of Material's snack bars everywhere.
///
/// Look it up *before* an await: whatever asked may be gone afterwards, while
/// this stays usable.
///
/// ```dart
/// final notices = Notices.maybeOf(context);
/// await Clipboard.setData(ClipboardData(text: link));
/// notices?.done(l10n.linkCopied);
/// ```
class Notices {
  const Notices._(this._overlay, this._area, this._scope);

  final OverlayState _overlay;

  /// The chat that asked, when it asked from inside one.
  final _NoticeAreaState? _area;

  /// Where the Tab key was going around when it asked. The overlay is outside
  /// of that, so a notice's button has to join it.
  final FocusScopeNode _scope;

  /// The notice each window shows. A window never shows two.
  static final _current = Expando<_Shown>();

  /// An offer that a notice without one has pushed aside. It comes back after
  /// that: "Link copied" must not cost anybody their Undo.
  static final _aside = Expando<_Shown>();

  /// The notices of the window [context] is in.
  static Notices of(BuildContext context) => maybeOf(context)!;

  static Notices? maybeOf(BuildContext context) {
    // A menu's action can run after the row that opened it has gone. It must
    // still do its work, only without a word about it.
    if (!context.mounted) return null;
    final overlay = _overlayOf(context);
    if (overlay == null) return null;
    return Notices._(
      overlay,
      context.findAncestorStateOfType<_NoticeAreaState>(),
      FocusScope.of(context, createDependency: false),
    );
  }

  /// Through the navigator, since menus hand on the navigator's own context,
  /// which is above its overlay.
  static OverlayState? _overlayOf(BuildContext context) =>
      Navigator.maybeOf(context, rootNavigator: true)?.overlay;

  /// Says that something worked. [action] offers to take it back. [duration]
  /// is for what takes longer than usual to read or to decide.
  void done(String text, {NoticeAction? action, Duration? duration}) =>
      _show(text, NoticeKind.done, action, duration);

  void info(String text, {NoticeAction? action, Duration? duration}) =>
      _show(text, NoticeKind.info, action, duration);

  /// [action] offers to try again.
  void failed(String text, {NoticeAction? action, Duration? duration}) =>
      _show(text, NoticeKind.failed, action, duration);

  /// Takes the notice that offers [action] away, if it is still there.
  void withdraw(NoticeAction action) {
    if (identical(_aside[_overlay]?.action, action)) _dropAside();
    final current = _current[_overlay];
    if (current != null && identical(current.action, action)) _end(current);
  }

  void _show(
    String text,
    NoticeKind kind,
    NoticeAction? action,
    Duration? duration,
  ) {
    if (!_overlay.mounted) return;
    // The new one takes the old one's place at once. Queued up, the answer to
    // the last click would show seconds after it.
    final previous = _current[_overlay];
    if (previous != null) {
      _takeOff(previous);
      if (action == null && previous.action != null && !previous.leaving) {
        _aside[_overlay] = previous;
      } else {
        previous.action?.onGone?.call();
      }
    }
    if (action != null) _dropAside();
    _putOn(_Shown(text, kind, action, duration, _area, _scope));
  }

  void _putOn(_Shown shown) {
    final entry = OverlayEntry(
      builder: (context) => _Notice(
        key: ObjectKey(shown),
        shown: shown,
        onGone: () => _end(shown),
      ),
    );
    shown.entry = entry;
    _current[_overlay] = shown;
    _overlay.insert(entry);
  }

  void _takeOff(_Shown shown) {
    _current[_overlay] = null;
    shown.entry
      ?..remove()
      ..dispose();
    shown.entry = null;
  }

  void _end(_Shown shown) {
    if (!identical(_current[_overlay], shown)) return;
    _takeOff(shown);
    shown.action?.onGone?.call();
    final aside = _aside[_overlay];
    _aside[_overlay] = null;
    if (aside != null && _overlay.mounted) _putOn(aside);
  }

  void _dropAside() {
    final aside = _aside[_overlay];
    _aside[_overlay] = null;
    aside?.action?.onGone?.call();
  }
}

/// One notice, on screen or set aside.
class _Shown {
  _Shown(
    this.text,
    this.kind,
    this.action,
    this.duration,
    this.area,
    this.scope,
  );

  final String text;
  final NoticeKind kind;
  final NoticeAction? action;

  /// Null: as long as [noticeDuration] says.
  final Duration? duration;
  final _NoticeAreaState? area;
  final FocusScopeNode scope;
  OverlayEntry? entry;

  /// Pressed, clicked away or timed out: only fading now.
  bool leaving = false;
}

/// The button of a notice, such as "Undo".
@immutable
class NoticeAction {
  const NoticeAction({
    required this.label,
    required this.onPressed,
    this.onGone,
  });

  final String label;
  final VoidCallback onPressed;

  /// Called once the notice has gone, pressed or not.
  final VoidCallback? onGone;
}

/// How long a notice stays. Long confirmations (a path, a warning about the
/// clipboard) get the time it takes to read them.
@visibleForTesting
Duration noticeDuration(
  String text,
  NoticeKind kind, {
  bool hasAction = false,
}) {
  if (kind == NoticeKind.failed) return const Duration(seconds: 6);
  if (hasAction) return const Duration(seconds: 5);
  final reading = 1000 + text.length * 50;
  return Duration(milliseconds: reading.clamp(2000, 6000));
}

/// One of possibly several chats in a window. A notice shows in the one that
/// asked for it; a menu is outside of all of them, so for its actions that is
/// the one last pressed.
class NoticeArea extends StatefulWidget {
  const NoticeArea({super.key, required this.child});

  final Widget child;

  @override
  State<NoticeArea> createState() => _NoticeAreaState();
}

/// Something a notice can hang below, in the coordinates of its overlay.
mixin _NoticePlace<T extends StatefulWidget> on State<T> {
  Rect? _boxIn(OverlayState overlay) {
    final box = context.findRenderObject();
    final over = overlay.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || over is! RenderBox) return null;
    return box.localToGlobal(Offset.zero, ancestor: over) & box.size;
  }

  /// The notice goes below the bottom edge of this.
  Rect? edgeIn(OverlayState overlay);

  /// Whether this is in the window of [overlay], and on top there.
  bool _showsIn(OverlayState overlay) =>
      identical(Notices._overlayOf(context), overlay) &&
      ModalRoute.isCurrentOf(context) != false;
}

class _NoticeAreaState extends State<NoticeArea> with _NoticePlace<NoticeArea> {
  static _NoticeAreaState? _lastPressed;

  @override
  void dispose() {
    if (_lastPressed == this) _lastPressed = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Listener(onPointerDown: (_) => _lastPressed = this, child: widget.child);

  /// Its top edge, inset like the cards in it.
  @override
  Rect? edgeIn(OverlayState overlay) {
    final box = _boxIn(overlay);
    if (box == null) return null;
    return Rect.fromLTRB(
      box.left + kNoticeGap,
      box.top,
      math.max(box.left + kNoticeGap, box.right - kNoticeGap),
      box.top,
    );
  }
}

/// Marks what notices hang below: the header of a chat. In an area without one
/// they show at the top of that, and over another page or a dialog at the top
/// of the window.
class NoticeAnchor extends StatefulWidget {
  const NoticeAnchor({super.key, required this.child});

  final Widget child;

  @override
  State<NoticeAnchor> createState() => _NoticeAnchorState();
}

class _NoticeAnchorState extends State<NoticeAnchor>
    with _NoticePlace<NoticeAnchor> {
  static final _mounted = <_NoticeAnchorState>{};

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
  }

  @override
  void dispose() {
    _mounted.remove(this);
    super.dispose();
  }

  _NoticeAreaState? get _area =>
      context.findAncestorStateOfType<_NoticeAreaState>();

  @override
  Rect? edgeIn(OverlayState overlay) => _boxIn(overlay);

  /// Where a notice from [asked] goes in [overlay]; null for the top of the
  /// window. Another chat's header is only used when no chat asked.
  static _NoticePlace? find(OverlayState overlay, _NoticeAreaState? asked) {
    final anchors = [
      for (final anchor in _mounted)
        if (anchor._showsIn(overlay)) anchor,
    ];
    final area =
        [asked, _NoticeAreaState._lastPressed, anchors.firstOrNull?._area]
            .where(
              (area) => area != null && area.mounted && area._showsIn(overlay),
            )
            .firstOrNull;
    // The newest: a call's header slides in over the chat's.
    return anchors.where((anchor) => anchor._area == area).lastOrNull ?? area;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Notice extends StatefulWidget {
  const _Notice({super.key, required this.shown, required this.onGone});

  final _Shown shown;
  final VoidCallback onGone;

  @override
  State<_Notice> createState() => _NoticeState();
}

class _NoticeState extends State<_Notice> with SingleTickerProviderStateMixin {
  late final _shown = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    reverseDuration: const Duration(milliseconds: 150),
  );
  late final _curve = CurvedAnimation(
    parent: _shown,
    curve: Curves.easeOutCubic,
  );
  Timer? _timer;
  _NoticePlace? _place;
  Rect? _edge;
  bool _started = false;
  bool _held = false;

  /// Around the button, in the focus scope of whoever asked.
  final _focus = FocusNode(
    debugLabel: 'notice',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _place = _find();
    _edge = _place?.edgeIn(Overlay.of(context));
    _follow();
    if (MediaQuery.disableAnimationsOf(context)) {
      _shown.value = 1;
    } else {
      _shown.forward();
    }
    _wait();
  }

  _NoticePlace? _find() =>
      _NoticeAnchorState.find(Overlay.of(context), widget.shown.area);

  /// Keeps below the header while that moves: the window changes size, a chat
  /// slides in on a phone, a call hides its bar. Looks after every frame there
  /// is, without asking for any.
  ///
  /// The place itself stays the same, also while a menu opens over it, unless
  /// it goes away.
  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_place case final place? when !place.mounted) _place = _find();
      final edge = _place?.edgeIn(Overlay.of(context));
      if (edge != _edge) setState(() => _edge = edge);
      _follow();
    });
  }

  void _wait() {
    _timer?.cancel();
    if (_held || _focus.hasFocus) return;
    final hasAction = widget.shown.action != null;
    _timer = Timer(
      widget.shown.duration ??
          noticeDuration(
            widget.shown.text,
            widget.shown.kind,
            hasAction: hasAction,
          ),
      _leave,
    );
  }

  /// Lets Tab reach the button, and waits while it has the focus.
  Widget _joinFocus(Widget child) {
    final scope = widget.shown.scope;
    if (widget.shown.action == null || !(scope.context?.mounted ?? false)) {
      return child;
    }
    return Focus(
      parentNode: scope,
      focusNode: _focus,
      onFocusChange: (_) {
        if (!widget.shown.leaving) _wait();
      },
      child: child,
    );
  }

  Future<void> _leave() async {
    _held = false;
    widget.shown.leaving = true;
    _timer?.cancel();
    if (!MediaQuery.disableAnimationsOf(context)) {
      await _shown.reverse().orCancel.catchError((_) {});
    }
    if (mounted) widget.onGone();
  }

  @override
  void deactivate() {
    // Back to where it was before Tab. Left to the Focus below, the page would
    // lose its place.
    if (_focus.hasFocus) {
      FocusManager.instance.primaryFocus?.unfocus(
        disposition: UnfocusDisposition.previouslyFocusedChild,
      );
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _focus.dispose();
    _curve.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final edge = _edge;
    final left = edge?.left ?? kNoticeGap;
    final width = edge?.width ?? size.width - 2 * kNoticeGap;
    return Positioned(
      left: left,
      width: math.max(0, width),
      // A bar that has slid out of the window keeps its place above it.
      top: math.max(edge?.bottom ?? 0, padding.top) + kNoticeGap,
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 1,
        child: AnimatedBuilder(
          animation: _curve,
          builder: (context, child) => Opacity(
            opacity: _curve.value,
            child: Transform.translate(
              offset: Offset(0, -8 * (1 - _curve.value)),
              child: child,
            ),
          ),
          child: MouseRegion(
            // Not onEnter: that also fires for a mouse that was lying there
            // when the notice came, which would hold it for good.
            onHover: (_) {
              _held = true;
              _timer?.cancel();
            },
            onExit: (_) {
              if (!_held) return;
              _held = false;
              _wait();
            },
            child: _joinFocus(
              GestureDetector(
                onTap: _leave,
                child: _NoticeCard(
                  text: widget.shown.text,
                  kind: widget.shown.kind,
                  action: widget.shown.action,
                  onAction: () {
                    if (widget.shown.leaving) return;
                    widget.shown.action?.onPressed();
                    _leave();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.text,
    required this.kind,
    required this.action,
    required this.onAction,
  });

  final String text;
  final NoticeKind kind;
  final NoticeAction? action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final action = this.action;
    const radius = 19.0;
    final (icon, tint) = switch (kind) {
      NoticeKind.done => (Icons.check, colors.textHeader),
      NoticeKind.info => (Icons.info_outline, colors.textHeader),
      NoticeKind.failed => (Icons.error_outline, colors.danger),
    };
    final style = context.text.messageBody.copyWith(
      color: colors.textHeader,
      fontSize: context.text.sized(13.5),
      height: 1.35,
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const Key('notice'),
        constraints: const BoxConstraints(
          minHeight: 2 * radius,
          maxWidth: kNoticeMaxWidth,
        ),
        decoration: ShapeDecoration(
          // Opaque: there is text right behind it.
          color: colors.menuSurface.withValues(alpha: 1),
          shape: shapes.rounded(radius, BorderSide(color: colors.cardBorder)),
          shadows: [
            BoxShadow(
              color: colors.scrim.withValues(alpha: 0.4),
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        padding: EdgeInsets.fromLTRB(13, 6, action == null ? 16 : 6, 6),
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: tint),
              const SizedBox(width: 9),
              Flexible(
                child: EmojiText(
                  text,
                  // An error's reason is often at its end.
                  maxLines: kind == NoticeKind.failed ? 10 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              if (action != null) ...[
                const SizedBox(width: 12),
                TextButton(
                  key: const Key('notice_action'),
                  onPressed: onAction,
                  style: TextButton.styleFrom(
                    foregroundColor: colors.textHeader,
                    backgroundColor: colors.textHeader.withValues(alpha: 0.1),
                    minimumSize: const Size(0, 26),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: style.copyWith(fontWeight: FontWeight.w600),
                    shape: shapes.rounded(13),
                  ),
                  child: Text(action.label),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
