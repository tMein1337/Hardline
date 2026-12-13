// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/app_layout.dart';
import '../../../theme/theme_context.dart';
import '../../chat/chat_panel.dart';
import '../../search/search_card.dart';
import '../../voice/floating/pip_card.dart';
import '../../search/search_prefs.dart';
import '../../search/search_query.dart';
import 'fill_cards.dart';
import '../../chat/backgrounds/chat_background.dart';
import '../selection_providers.dart';
import 'floating_card.dart';
import 'room_card.dart';
import 'shell_prefs.dart';
import 'side_card.dart';
import 'space_dock.dart';
import 'user_card.dart';

/// The room card never gets shorter than this to make room for the cards
/// below it.
const kMinRoomCardHeight = 180.0;

/// How long the pointer rests on the left edge before the dock comes out.
const kDockOpenDelay = Duration(milliseconds: 300);

/// How long the dock stays after the pointer has left it.
const kDockCloseDelay = Duration(milliseconds: 450);

/// How far in from the window edge the pointer brings the dock out: the
/// margin and the room card's own padding, up to its room icons.
const kDockHoverStripWidth = kCardMargin + 12;

/// How far the region reaches once the dock is out: past the dock card's
/// right edge. Showing and hiding use different edges, so the dock only goes
/// once the pointer has left the dock itself, not the narrow strip that
/// brought it out.
const kDockOpenStripWidth = kCardMargin + kDockWidth + kCardMargin;

/// The floating layouts: the conversation as a base plate, with the spaces
/// dock, the room card and the side card laid over it.
///
/// Pinned cards keep their space free, so nothing pinned covers a message.
/// Cards that are only peeking float over the conversation. Narrow windows
/// (portrait) pin nothing; very wide ones (ultrawide) cap the conversation's
/// width and keep the side card open.
class FloatingShell extends ConsumerStatefulWidget {
  const FloatingShell({super.key, required this.layout});

  final AppLayout layout;

  @override
  ConsumerState<FloatingShell> createState() => _FloatingShellState();
}

class _FloatingShellState extends ConsumerState<FloatingShell> {
  /// The dock is out because the pointer rested on the edge.
  bool _peek = false;

  /// The dock is out because the space name was clicked; it stays until the
  /// name is clicked again.
  bool _clickOpen = false;

  Timer? _openTimer;
  Timer? _closeTimer;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _openTimer?.cancel();
    _closeTimer?.cancel();
    super.dispose();
  }

  /// Ctrl+K and Ctrl+F, wherever the focus is — but only while nothing is
  /// open on top of the shell, so a dialog or the viewer keeps its own keys.
  bool _onKey(KeyEvent event) {
    if (!mounted) return false;
    final action = appHotkeyFor(
      event,
      ref.read(appHotkeysProvider),
      HardwareKeyboard.instance.logicalKeysPressed,
    );
    if (action == null) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    unawaited(
      showSearchCard(
        context,
        ref,
        scope: action == AppHotkey.searchRoom
            ? SearchScope.room
            : SearchScope.everywhere,
      ),
    );
    return true;
  }

  void _hoverIn() {
    _closeTimer?.cancel();
    if (_peek) return;
    _openTimer?.cancel();
    _openTimer = Timer(kDockOpenDelay, () {
      if (mounted) setState(() => _peek = true);
    });
  }

  void _hoverKeep() => _closeTimer?.cancel();

  void _hoverOut() {
    _openTimer?.cancel();
    if (!_peek || _clickOpen) return;
    _closeTimer?.cancel();
    _closeTimer = Timer(kDockCloseDelay, () {
      if (mounted) setState(() => _peek = false);
    });
  }

  void _toggleClickOpen() => setState(() {
    _clickOpen = !_clickOpen;
    if (!_clickOpen) _peek = false;
  });

  /// A click on the space name pins the dock, and a second one unpins it:
  /// the same setting as Appearance › Hide the spaces dock, so it stays
  /// after a restart. Portrait windows pin nothing, so there the click only
  /// opens the dock until the next click.
  void _onSpaceName({required bool portrait}) {
    if (portrait) return _toggleClickOpen();
    final notifier = ref.read(shellPrefsProvider.notifier);
    setState(() {
      _peek = false;
      _clickOpen = false;
    });
    unawaited(
      notifier.update((p) => p.copyWith(dockAutoHide: !p.dockAutoHide)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(shellPrefsProvider);
    final rich = widget.layout == AppLayout.informationRich;

    return LayoutBuilder(
      builder: (context, constraints) {
        final shape = WindowShape.of(constraints.maxWidth, prefs);
        final portrait = shape == WindowShape.portrait;

        final dockPinned = !prefs.dockAutoHide && !portrait;
        final dockOut = dockPinned || _peek || _clickOpen;
        // In portrait the room card comes and goes with the dock.
        final roomOut = !portrait || _peek || _clickOpen;
        final sideOpen = prefs.sideCardOpen || shape == WindowShape.ultrawide;

        final leftReserve = portrait
            ? 0.0
            : kCardMargin +
                  // A dock opened by a click stays, so the chat makes room
                  // for it; one only peeking on hover floats over.
                  (dockPinned || _clickOpen ? kDockWidth + kCardMargin : 0) +
                  kRoomCardWidth;
        final rightReserve = sideOpen && !portrait
            ? kSideCardWidth + 2 * kCardMargin
            : 0.0;

        Widget chat = const ChatPanel();
        if (shape == WindowShape.ultrawide) {
          chat = Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: prefs.maxChatWidth),
              child: chat,
            ),
          );
        }

        final groupWidth = kDockWidth + kCardMargin + kRoomCardWidth;

        // Coming back into the window anywhere but the strip or the cards
        // puts away a dock that came out as the pointer left.
        return MouseRegion(
          opaque: false,
          onEnter: (_) => _hoverOut(),
          child: Stack(
            key: Key('floating_shell_${shape.name}'),
            children: [
              // The base plate's background reaches every edge; only what is
              // on it keeps clear of the pinned cards.
              const Positioned.fill(child: _BasePlateBackground()),
              AnimatedPositioned(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                left: leftReserve,
                right: rightReserve,
                top: 0,
                bottom: 0,
                child: chat,
              ),
              Positioned(
                left: kCardMargin,
                top: kCardMargin,
                bottom: kCardMargin,
                width: groupWidth,
                child: MouseRegion(
                  opaque: false,
                  hitTestBehavior: HitTestBehavior.deferToChild,
                  onEnter: (_) => _hoverKeep(),
                  onExit: (_) => _hoverOut(),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: dockOut ? 1 : 0),
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, _) => _LeftGroup(
                      dockT: t,
                      roomOut: roomOut,
                      rich: rich,
                      wideFill: rich && dockPinned,
                      dockHidden: !dockOut,
                      onSpaceName: () => _onSpaceName(portrait: portrait),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: kCardMargin,
                top: kCardMargin,
                bottom: kCardMargin,
                width: kSideCardWidth,
                child: IgnorePointer(
                  ignoring: !sideOpen,
                  child: AnimatedSlide(
                    offset: sideOpen ? Offset.zero : const Offset(0.08, 0),
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: sideOpen ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Column(
                        children: [
                          Expanded(
                            flex: 3,
                            child: SideCard(
                              onClose: shape == WindowShape.ultrawide
                                  ? null
                                  : () => ref
                                        .read(shellPrefsProvider.notifier)
                                        .update(
                                          (p) =>
                                              p.copyWith(sideCardOpen: false),
                                        ),
                            ),
                          ),
                          if (rich && prefs.showSecondSideCard) ...[
                            const SizedBox(height: kCardMargin),
                            const Expanded(
                              flex: 2,
                              child: SideCard(second: true),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // The hover strip along the left edge that brings the dock out:
              // from the window edge to just before the room icons. Above the
              // cards, so the room card under it cannot swallow the hover, and
              // translucent, so clicks still reach the card. It stays while the
              // dock is out: a pointer that opened the dock and leaves without
              // ever touching it must close it again, and only this region sees
              // that pointer leave.
              if (!dockPinned)
                Positioned(
                  key: const Key('dock_hover_strip'),
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: _peek ? kDockOpenStripWidth : kDockHoverStripWidth,
                  child: MouseRegion(
                    opaque: false,
                    onEnter: (_) => _hoverIn(),
                    // Any way out, the window's own edge included: outside
                    // the window nothing is a trigger.
                    onExit: (_) => _hoverOut(),
                  ),
                ),
              // The call, small, while it is not on screen.
              const PipCard(),
            ],
          ),
        );
      },
    );
  }
}

/// Dock, room card and — in Information-rich — the cards below the room card.
class _LeftGroup extends ConsumerWidget {
  const _LeftGroup({
    required this.dockT,
    required this.roomOut,
    required this.rich,
    required this.wideFill,
    required this.dockHidden,
    required this.onSpaceName,
  });

  /// 0 hidden, 1 out.
  final double dockT;
  final bool roomOut;
  final bool rich;

  /// The cards below span the dock's width too, because the dock is pinned
  /// and only as tall as its entries.
  final bool wideFill;
  final bool dockHidden;
  final VoidCallback onSpaceName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dock = IgnorePointer(
      ignoring: dockT < 0.5,
      child: Opacity(
        opacity: dockT,
        child: Transform.translate(
          offset: Offset(-18 * (1 - dockT), 0),
          child: SpaceDock(fitContent: rich),
        ),
      ),
    );

    Widget fade(Widget child) => IgnorePointer(
      ignoring: !roomOut,
      child: AnimatedOpacity(
        opacity: roomOut ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: child,
      ),
    );

    return CustomMultiChildLayout(
      delegate: _LeftLayout(dockT: dockT, wideFill: wideFill, rich: rich),
      children: [
        LayoutId(
          id: _Slot.room,
          child: fade(
            RoomCard(
              dockHidden: dockHidden,
              onSpaceName: onSpaceName,
              userInside: !rich,
            ),
          ),
        ),
        if (rich) LayoutId(id: _Slot.fill, child: fade(const _FillColumn())),
        LayoutId(id: _Slot.dock, child: dock),
      ],
    );
  }
}

enum _Slot { dock, room, fill }

class _LeftLayout extends MultiChildLayoutDelegate {
  _LeftLayout({
    required this.dockT,
    required this.wideFill,
    required this.rich,
  });

  final double dockT;
  final bool wideFill;
  final bool rich;

  @override
  void performLayout(Size size) {
    final roomX = dockT * (kDockWidth + kCardMargin);
    final fullWidth = kDockWidth + kCardMargin + kRoomCardWidth;

    var fillHeight = 0.0;
    if (hasChild(_Slot.fill)) {
      final width = wideFill ? fullWidth : kRoomCardWidth;
      final fill = layoutChild(
        _Slot.fill,
        BoxConstraints(
          minWidth: width,
          maxWidth: width,
          maxHeight: (size.height - kMinRoomCardHeight).clamp(0, size.height),
        ),
      );
      fillHeight = fill.height;
      positionChild(
        _Slot.fill,
        Offset(wideFill ? 0 : roomX, size.height - fillHeight),
      );
    }

    final roomHeight = (size.height - fillHeight).clamp(0.0, size.height);
    layoutChild(
      _Slot.room,
      BoxConstraints.tightFor(width: kRoomCardWidth, height: roomHeight),
    );
    positionChild(_Slot.room, Offset(roomX, 0));

    final dockMax = wideFill
        ? (size.height - fillHeight).clamp(0.0, size.height)
        : size.height;
    layoutChild(
      _Slot.dock,
      rich
          ? BoxConstraints(maxWidth: kDockWidth, maxHeight: dockMax)
          : BoxConstraints.tightFor(width: kDockWidth, height: dockMax),
    );
    positionChild(_Slot.dock, Offset.zero);
  }

  @override
  bool shouldRelayout(_LeftLayout old) =>
      old.dockT != dockT || old.wideFill != wideFill || old.rich != rich;
}

/// Information-rich: the edge to drag, "Live now", "For you", then the
/// account. The fill cards have priority up to their maximum; the room card
/// above gets what is left and scrolls. Empty cards are not drawn.
class _FillColumn extends ConsumerStatefulWidget {
  const _FillColumn();

  @override
  ConsumerState<_FillColumn> createState() => _FillColumnState();
}

class _FillColumnState extends ConsumerState<_FillColumn> {
  final _cardsKey = GlobalKey();
  double _dragStart = 0;

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(shellPrefsProvider);
    final live = ref.watch(liveNowVisibleProvider);
    final forYou = ref.watch(forYouVisibleProvider);
    final hasCards = live || forYou;

    final cards = Column(
      key: _cardsKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (live) const LiveNowCard(),
        if (live && forYou) const SizedBox(height: kCardMargin),
        if (forYou) const ForYouCard(),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasCards) ...[
          _FillEdge(
            enabled: prefs.dragFillEdge,
            onStart: () {
              final box =
                  _cardsKey.currentContext?.findRenderObject() as RenderBox?;
              _dragStart = box?.size.height ?? 0;
            },
            onDrag: (dy) {
              _dragStart -= dy;
              ref
                  .read(shellPrefsProvider.notifier)
                  .update(
                    (p) => p.copyWith(
                      fillHeight: () => _dragStart.clamp(0, 2000).toDouble(),
                    ),
                    commit: false,
                  );
            },
            onEnd: () => ref.read(shellPrefsProvider.notifier).update((p) => p),
            onReset: () => ref
                .read(shellPrefsProvider.notifier)
                .update((p) => p.copyWith(fillHeight: () => null)),
          ),
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: prefs.dragFillEdge
                    ? prefs.fillHeight ?? double.infinity
                    : double.infinity,
              ),
              child: SingleChildScrollView(child: cards),
            ),
          ),
        ],
        const SizedBox(height: kCardMargin),
        const FloatingCard(
          padding: EdgeInsets.all(4),
          child: UserCard(framed: true),
        ),
      ],
    );
  }
}

/// The gap above the fill cards, which can be dragged to share the height
/// between them and the room card. Double-click hands it back to the
/// automatic rule.
class _FillEdge extends StatefulWidget {
  const _FillEdge({
    required this.enabled,
    required this.onStart,
    required this.onDrag,
    required this.onEnd,
    required this.onReset,
  });

  final bool enabled;
  final VoidCallback onStart;
  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;
  final VoidCallback onReset;

  @override
  State<_FillEdge> createState() => _FillEdgeState();
}

class _FillEdgeState extends State<_FillEdge> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox(height: kCardMargin);
    return MouseRegion(
      key: const Key('fill_edge'),
      cursor: SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (_) => widget.onStart(),
        onVerticalDragUpdate: (d) => widget.onDrag(d.delta.dy),
        onVerticalDragEnd: (_) => widget.onEnd(),
        onDoubleTap: widget.onReset,
        child: SizedBox(
          height: kCardMargin,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: _hovered ? 48 : 0,
              height: 4,
              decoration: ShapeDecoration(
                color: context.colors.textMuted,
                shape: const StadiumBorder(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The chat background, under the whole window.
class _BasePlateBackground extends ConsumerWidget {
  const _BasePlateBackground();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roomId = ref.watch(selectedRoomIdProvider);
    final background = roomId == null
        ? ref.watch(chatBackgroundsProvider).global
        : ref.watch(roomChatBackgroundProvider(roomId));
    return RepaintBoundary(
      child: ChatBackdropView(
        background: background,
        base: context.colors.timelineBackground,
      ),
    );
  }
}
