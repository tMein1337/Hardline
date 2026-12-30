// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/app_layout.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_windows.dart';
import '../split_chat_area.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/floating/pip_card.dart';
import '../../voice/livekit_call_controller.dart' show CallStatus;
import 'fill_cards.dart';
import 'first_start_tour.dart';
import '../../chat/backgrounds/chat_background.dart';
import '../../rooms/room_cards_open.dart';
import '../pane_drag.dart';
import '../selection_providers.dart';
import 'floating_card.dart';
import 'room_card.dart';
import 'shell_prefs.dart';
import 'side_card.dart';
import 'dm_drag.dart';
import 'space_dock.dart';
import 'user_card.dart';

/// The room card never gets shorter than this to make room for the cards
/// below it.
const kMinRoomCardHeight = 180.0;

/// What the call tile adds to that while a call runs.
const kCallTileHeight = 90.0;

/// The account card and the gaps above it. The call tile never takes this.
const kMinFillHeight = 90.0;

/// How long the pointer rests on the left edge before the dock comes out.
const kDockOpenDelay = Duration(milliseconds: 300);

/// How long the dock stays after the pointer has left it.
const kDockCloseDelay = Duration(milliseconds: 450);

/// How far in from the window edge the pointer brings the dock out: the
/// margin and the room card's own padding, up to its room icons.
const kDockHoverStripWidth = kCardMargin + 12;

/// How far from the window edge the pointer may be while the dock is out:
/// past the dock card's right edge. Showing and hiding use different edges,
/// so the dock only goes once the pointer has left the dock itself, not the
/// narrow strip that brought it out.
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
    final prefs = ref.read(prefsProvider);
    settleFirstStartTour(prefs);
    // The first time the window opens after a first sign-in here, the tour
    // starts once the cards it points at are laid out. Only in the main
    // window: one opened with "Open in new window" reads the same setting,
    // and would show it a second time beside the first.
    if (!ref.read(isAccountWindowProvider) && firstStartTourPending(prefs)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(tourProvider) == null) {
          ref.read(tourProvider.notifier).start();
        }
      });
    }
  }

  @override
  void dispose() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    super.dispose();
  }

  /// Follows the pointer and decides from where it is, not from which
  /// widget it entered or left. Several regions each starting and stopping
  /// the timers got in each other's way: crossing the card margin cancelled
  /// an opening, and the dock sliding in under a resting pointer closed it.
  ///
  /// [x] is the pointer's distance from the left edge, or null once it is
  /// outside the shell: outside the window nothing is a trigger. [openZone]
  /// is how far the dock keeps while it is out.
  void _pointerAt(double? x, {required double openZone}) {
    if (_peek) {
      _openTimer?.cancel();
      _openTimer = null;
      if (x != null && x < openZone) {
        _closeTimer?.cancel();
        _closeTimer = null;
      } else if (!_clickOpen) {
        _closeTimer ??= Timer(kDockCloseDelay, () {
          _closeTimer = null;
          // The pointer is on a card of a room's in here; build picks this
          // up again once that has closed.
          if (!mounted || ref.read(roomCardsOpenProvider) > 0) return;
          setState(() => _peek = false);
        });
      }
      return;
    }
    _closeTimer?.cancel();
    _closeTimer = null;
    if (x != null && x < kDockHoverStripWidth) {
      _openTimer ??= Timer(kDockOpenDelay, () {
        _openTimer = null;
        if (mounted) setState(() => _peek = true);
      });
    } else {
      _openTimer?.cancel();
      _openTimer = null;
    }
  }

  void _toggleClickOpen() => setState(() {
    _clickOpen = !_clickOpen;
    if (!_clickOpen) _peek = false;
  });

  /// A click on the space name pins the dock, and a second one unpins it:
  /// the same setting as Appearance › Pin spaces dock (its own one in an
  /// ultrawide window), so it stays after a restart. Portrait windows pin
  /// nothing, so there the click only opens the dock until the next click.
  void _onSpaceName({required bool portrait, required bool wide}) {
    if (portrait) return _toggleClickOpen();
    final notifier = ref.read(shellPrefsProvider.notifier);
    setState(() {
      _peek = false;
      _clickOpen = false;
    });
    unawaited(
      notifier.update(
        (p) => wide
            ? p.copyWith(dockAutoHideWide: !p.dockAutoHideWide)
            : p.copyWith(dockAutoHide: !p.dockAutoHide),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(shellPrefsProvider);
    final rich = widget.layout == AppLayout.informationRich;
    // A dock on its way out, or out, on hover goes when the tour starts: the
    // pointer may lie still and report nothing more.
    ref.listen<TourStep?>(tourProvider, (previous, step) {
      if (previous != null || step == null) return;
      _openTimer?.cancel();
      _openTimer = null;
      _closeTimer?.cancel();
      _closeTimer = null;
      if (_peek) setState(() => _peek = false);
    });
    // As if the pointer had just left; if it is still on the dock, the shell
    // hears of it again now that nothing covers it.
    ref.listen(roomCardsOpenProvider, (_, open) {
      if (open == 0 && _peek) _pointerAt(null, openZone: 0);
    });

    return LayoutBuilder(
      builder: (context, constraints) {
        final shape = WindowShape.of(constraints.maxWidth, prefs);
        final portrait = shape == WindowShape.portrait;

        final wide = shape == WindowShape.ultrawide;
        final dockPinned =
            !portrait && !(wide ? prefs.dockAutoHideWide : prefs.dockAutoHide);
        // A direct chat on its way to a pin zone brings the dock out too.
        final dragging = ref.watch(dmDragProvider.select((d) => d != null));
        // In portrait the room card comes and goes with the dock. The tour
        // brings it out while it points at something on it.
        final tourStep = ref.watch(tourProvider);
        final tourOnLeft =
            tourStep != null &&
            tourStep != TourStep.sideCard &&
            tourStep != TourStep.attach;
        // In portrait the cards lie over the chat, and under the tour's mask
        // nobody can put them away: one the step is not about goes.
        final tourElsewhere = portrait && tourStep != null && !tourOnLeft;
        // They would cover where a chat dragged by its header can be let go.
        final chatDragged =
            portrait &&
            ref.watch(paneDragProvider.select((drag) => drag != null));
        final leftOut = (_peek || _clickOpen) && !tourElsewhere && !chatDragged;
        final dockOut =
            dockPinned || leftOut || dragging || tourStep == TourStep.join;
        final roomOut = !portrait || leftOut || dragging || tourOnLeft;
        final sideOpen =
            (wide ? prefs.sideCardOpenWide : prefs.sideCardOpen) &&
            !(portrait &&
                tourStep != null &&
                (tourStep != TourStep.sideCard ||
                    // Without its tabs the step points at the button the
                    // card would lie on.
                    ref.watch(sideCardShowsCallProvider) ||
                    ref.watch(sideCardShowsFollowingProvider)));
        if (wide != ref.read(ultrawideWindowProvider)) {
          // Not during build: the button and the call read it.
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => ref.read(ultrawideWindowProvider.notifier).set(wide),
          );
        }

        // A dock opened by a click stays, so the chat makes room for it; one
        // only peeking on hover floats over.
        final dockReserve = dockPinned || _clickOpen
            ? kDockWidth + kCardMargin
            : 0.0;
        final sideBeside = sideOpen && !portrait;
        final sideShown = sideOpen && !chatDragged;
        final (roomWidth, sideWidth) = cardWidths(
          window: constraints.maxWidth,
          room: prefs.roomCardWidth,
          side: prefs.sideCardWidth,
          dockReserve: dockReserve,
          sideBeside: sideBeside,
          portrait: portrait,
        );

        final leftReserve = portrait
            ? 0.0
            : kCardMargin + dockReserve + roomWidth;
        // The chat keeps its own margin to whatever is beside it, so each
        // side reserves the card and the margin outside it, nothing more:
        // the gaps either side of the chat's cards stay the same.
        final rightReserve = sideBeside ? sideWidth + kCardMargin : 0.0;

        final chat = SplitChatArea(
          maxPaneWidth: shape == WindowShape.ultrawide
              ? prefs.maxChatWidth
              : null,
        );

        final groupWidth = kDockWidth + kCardMargin + roomWidth;

        // A pinned dock has nothing to bring out or put away.
        //
        // While the dock is out, the pointer may be anywhere on it: showing
        // and hiding use different edges. In portrait the room card comes
        // out with the dock, so there the zone covers both.
        final openZone = portrait
            ? kCardMargin + groupWidth + kCardMargin
            : kDockOpenStripWidth;
        void track(double? x) {
          if (dockPinned) return;
          // Under the tour's mask the edge does nothing, like the rest.
          _pointerAt(tourStep == null ? x : null, openZone: openZone);
        }

        return MouseRegion(
          opaque: false,
          onEnter: (event) => track(event.localPosition.dx),
          onHover: (event) => track(event.localPosition.dx),
          onExit: (_) => track(null),
          // The tour's mask hides what is under it from screen readers too:
          // only in here, not the update banner above the shell.
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            child: Stack(
              key: Key('floating_shell_${shape.name}'),
              children: [
                // The base plate's background reaches every edge; only what is
                // on it keeps clear of the pinned cards.
                const Positioned.fill(child: _BasePlateBackground()),
                // A handle on the left edge while the dock is away, where the
                // pointer brings it out.
                Positioned(
                  left: kDockHandleLeft,
                  top: 0,
                  bottom: 0,
                  width: kDockHandleSize.width,
                  child: IgnorePointer(
                    child: Center(
                      child: AnimatedOpacity(
                        key: const Key('dock_edge_handle'),
                        opacity: dockOut ? 0 : 1,
                        duration: const Duration(milliseconds: 200),
                        child: Container(
                          width: kDockHandleSize.width,
                          height: kDockHandleSize.height,
                          decoration: ShapeDecoration(
                            color: context.colors.textHeader.withValues(
                              alpha: tourStep == TourStep.spaces ? 0.85 : 0.4,
                            ),
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  left: leftReserve,
                  right: rightReserve,
                  top: 0,
                  bottom: 0,
                  child: KeyedSubtree(
                    key: const Key('floating_chat_area'),
                    // The keyboard is the tour's while it runs.
                    child: ExcludeFocus(
                      excluding: tourStep != null,
                      child: chat,
                    ),
                  ),
                ),
                Positioned(
                  left: kCardMargin,
                  top: kCardMargin,
                  bottom: kCardMargin,
                  width: groupWidth,
                  child: ExcludeFocus(
                    excluding: tourStep != null,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: dockOut ? 1 : 0),
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      builder: (context, t, _) => _LeftGroup(
                        dockT: t,
                        roomWidth: roomWidth,
                        roomOut: roomOut,
                        rich: rich,
                        wideFill: rich && dockPinned,
                        dockHidden: !dockOut,
                        onSpaceName: () =>
                            _onSpaceName(portrait: portrait, wide: wide),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: kCardMargin,
                  top: kCardMargin,
                  bottom: kCardMargin,
                  width: sideWidth,
                  child: IgnorePointer(
                    ignoring: !sideShown,
                    child: AnimatedSlide(
                      offset: sideShown ? Offset.zero : const Offset(0.08, 0),
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      child: AnimatedOpacity(
                        opacity: sideShown ? 1 : 0,
                        duration: const Duration(milliseconds: 200),
                        // Nor is written in out of sight.
                        child: ExcludeFocus(
                          excluding: tourStep != null || !sideOpen,
                          child: _SideColumn(
                            showSecond: rich && prefs.showSecondSideCard,
                            onClose: () => ref
                                .read(shellPrefsProvider.notifier)
                                .update(
                                  (p) => wide
                                      ? p.copyWith(sideCardOpenWide: false)
                                      : p.copyWith(sideCardOpen: false),
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // The cards' inner edges can be dragged. Nothing shows: the
                // pointer turns into a resize cursor a few pixels either side.
                if (roomOut)
                  _EdgeDrag(
                    key: const Key('room_card_edge'),
                    x:
                        kCardMargin +
                        (dockOut ? kDockWidth + kCardMargin : 0) +
                        roomWidth,
                    width: roomWidth,
                    grows: 1,
                    max: _maxWidth(
                      kRoomCardRange,
                      constraints.maxWidth -
                          kCardMargin -
                          dockReserve -
                          (sideBeside ? sideWidth + kCardMargin : 0),
                      portrait,
                    ),
                    min: kRoomCardRange.$1,
                    onChanged: (w, {required commit}) => ref
                        .read(shellPrefsProvider.notifier)
                        .update(
                          (p) => p.copyWith(roomCardWidth: w),
                          commit: commit,
                        ),
                    onReset: () => ref
                        .read(shellPrefsProvider.notifier)
                        .update(
                          (p) =>
                              p.copyWith(roomCardWidth: kDefaultRoomCardWidth),
                        ),
                  ),
                if (sideShown)
                  _EdgeDrag(
                    key: const Key('side_card_edge'),
                    x: constraints.maxWidth - kCardMargin - sideWidth,
                    width: sideWidth,
                    grows: -1,
                    max: _maxWidth(
                      kSideCardRange,
                      portrait
                          ? constraints.maxWidth - 2 * kCardMargin
                          : constraints.maxWidth - kCardMargin - leftReserve,
                      portrait,
                    ),
                    min: kSideCardRange.$1,
                    onChanged: (w, {required commit}) => ref
                        .read(shellPrefsProvider.notifier)
                        .update(
                          (p) => p.copyWith(sideCardWidth: w),
                          commit: commit,
                        ),
                    onReset: () => ref
                        .read(shellPrefsProvider.notifier)
                        .update(
                          (p) =>
                              p.copyWith(sideCardWidth: kDefaultSideCardWidth),
                        ),
                  ),
                // The call, small, while it is not on screen.
                const PipCard(),
                // The first-start tour, over everything else.
                Positioned.fill(child: TourLayer(dockHandle: !dockOut)),
              ],
            ),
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
    required this.roomWidth,
    required this.roomOut,
    required this.rich,
    required this.wideFill,
    required this.dockHidden,
    required this.onSpaceName,
  });

  /// 0 hidden, 1 out.
  final double dockT;
  final double roomWidth;
  final bool roomOut;
  final bool rich;

  /// The cards below span the dock's width too, because the dock is pinned:
  /// it ends above them, level with the room card.
  final bool wideFill;
  final bool dockHidden;
  final VoidCallback onSpaceName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(callStatusTickProvider);
    final inCall = ref.watch(callControllerProvider).status != CallStatus.idle;
    final textScale = math.max(1.0, context.text.scale);
    final dock = IgnorePointer(
      ignoring: dockT < 0.5,
      child: Opacity(
        opacity: dockT,
        child: Transform.translate(
          offset: Offset(-18 * (1 - dockT), 0),
          child: const SpaceDock(),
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
      delegate: _LeftLayout(
        dockT: dockT,
        roomWidth: roomWidth,
        wideFill: wideFill,
        rich: rich,
        minRoomHeight:
            kMinRoomCardHeight + (inCall ? kCallTileHeight * textScale : 0),
        minFillHeight: kMinFillHeight * textScale,
      ),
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
    required this.roomWidth,
    required this.wideFill,
    required this.rich,
    required this.minRoomHeight,
    required this.minFillHeight,
  });

  final double dockT;
  final double roomWidth;
  final bool wideFill;
  final bool rich;
  final double minRoomHeight;
  final double minFillHeight;

  @override
  void performLayout(Size size) {
    final roomX = dockT * (kDockWidth + kCardMargin);
    final fullWidth = kDockWidth + kCardMargin + roomWidth;

    var fillHeight = 0.0;
    if (hasChild(_Slot.fill)) {
      final width = wideFill ? fullWidth : roomWidth;
      final minRoom = math.min(
        minRoomHeight,
        math.max(kMinRoomCardHeight, size.height - minFillHeight),
      );
      final fill = layoutChild(
        _Slot.fill,
        BoxConstraints(
          minWidth: width,
          maxWidth: width,
          maxHeight: (size.height - minRoom).clamp(0, size.height),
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
      BoxConstraints.tightFor(width: roomWidth, height: roomHeight),
    );
    positionChild(_Slot.room, Offset(roomX, 0));

    final dockHeight = wideFill ? roomHeight : size.height;
    layoutChild(
      _Slot.dock,
      BoxConstraints.tightFor(width: kDockWidth, height: dockHeight),
    );
    positionChild(_Slot.dock, Offset.zero);
  }

  @override
  bool shouldRelayout(_LeftLayout old) =>
      old.dockT != dockT ||
      old.roomWidth != roomWidth ||
      old.wideFill != wideFill ||
      old.rich != rich ||
      old.minRoomHeight != minRoomHeight ||
      old.minFillHeight != minFillHeight;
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
          _CardGapDrag(
            key: const Key('fill_edge'),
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

/// The side card and — in Information-rich — the second one below it. The gap
/// between them can be dragged to share the height.
class _SideColumn extends ConsumerStatefulWidget {
  const _SideColumn({required this.showSecond, required this.onClose});

  final bool showSecond;
  final VoidCallback onClose;

  @override
  ConsumerState<_SideColumn> createState() => _SideColumnState();
}

class _SideColumnState extends ConsumerState<_SideColumn> {
  double _dragTop = 0;

  @override
  Widget build(BuildContext context) {
    final first = SideCard(onClose: widget.onClose);
    final prefs = ref.watch(shellPrefsProvider);
    final notifier = ref.read(shellPrefsProvider.notifier);
    // Larger text needs more height; the rows around smaller text stay.
    final least = kMinSideCardHeight * math.max(1, context.text.scale);
    return LayoutBuilder(
      builder: (context, constraints) {
        final space = (constraints.maxHeight - kCardMargin).clamp(
          0.0,
          double.infinity,
        );
        double topFor(double split) =>
            sideCardTopHeight(space: space, split: split, least: least);
        final top = topFor(
          prefs.dragFillEdge ? prefs.sideSplit : kDefaultSideSplit,
        );
        return Column(
          children: [
            SizedBox(
              height: widget.showSecond ? top : constraints.maxHeight,
              child: first,
            ),
            if (widget.showSecond) ...[
              _CardGapDrag(
                key: const Key('side_split_edge'),
                // Too short to share: what was dragged before stays.
                enabled: prefs.dragFillEdge && space > 2 * least,
                onStart: () => _dragTop = top,
                onDrag: (dy) {
                  _dragTop += dy;
                  final split = topFor(_dragTop / space) / space;
                  notifier.update(
                    (p) => p.copyWith(sideSplit: split),
                    commit: false,
                  );
                },
                onEnd: () => notifier.update((p) => p),
                onReset: () => notifier.update(
                  (p) => p.copyWith(sideSplit: kDefaultSideSplit),
                ),
              ),
              const Expanded(child: SideCard(second: true)),
            ],
          ],
        );
      },
    );
  }
}

/// How tall the upper of two side cards is when they share [space] and it
/// takes [split] of it: each keeps [least], or half of what there is when
/// both do not fit.
@visibleForTesting
double sideCardTopHeight({
  required double space,
  required double split,
  required double least,
}) {
  if (space <= 2 * least) return space / 2;
  return (space * split).clamp(least, space - least).toDouble();
}

/// The gap between two cards above each other, which can be dragged to share
/// the height between them. Double-click hands it back to the automatic rule.
class _CardGapDrag extends StatefulWidget {
  const _CardGapDrag({
    super.key,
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
  State<_CardGapDrag> createState() => _CardGapDragState();
}

class _CardGapDragState extends State<_CardGapDrag> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox(height: kCardMargin);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Measured from where the button went down, so the gap stays under
        // the pointer.
        dragStartBehavior: DragStartBehavior.down,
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
        light: context.colors.hasDarkText,
      ),
    );
  }
}

/// The widths the cards get in a window [window] wide: what was dragged,
/// but never so wide that the conversation beside them drops below
/// [kMinChatWidthWhenDragging], and never below each card's minimum.
@visibleForTesting
(double, double) cardWidths({
  required double window,
  required double room,
  required double side,
  required double dockReserve,
  required bool sideBeside,
  required bool portrait,
}) {
  if (portrait) {
    final most = window - 2 * kCardMargin;
    return (
      room.clamp(kRoomCardRange.$1, most.clamp(kRoomCardRange.$1, room)),
      side.clamp(kSideCardRange.$1, most.clamp(kSideCardRange.$1, side)),
    );
  }
  var r = room;
  var s = side;
  double chat() =>
      window -
      kCardMargin -
      dockReserve -
      r -
      (sideBeside ? s + kCardMargin : 0);
  // Too little room: take it back from the side card first, then the room
  // card, each down to its minimum.
  var short = kMinChatWidthWhenDragging - chat();
  if (short > 0 && sideBeside) {
    final give = (s - kSideCardRange.$1).clamp(0.0, short);
    s -= give;
    short -= give;
  }
  if (short > 0) {
    r -= (r - kRoomCardRange.$1).clamp(0.0, short);
  }
  return (r, s);
}

double _maxWidth((double, double) range, double space, bool portrait) {
  final room = portrait ? space : space - kMinChatWidthWhenDragging;
  return room.clamp(range.$1, range.$2).toDouble();
}

/// An invisible strip over a card's edge that drags it wider or narrower.
/// Double-click puts the default back.
class _EdgeDrag extends StatefulWidget {
  const _EdgeDrag({
    super.key,
    required this.x,
    required this.width,
    required this.grows,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onReset,
  });

  /// Where the edge is, from the left.
  final double x;
  final double width;

  /// 1 when dragging right widens the card, -1 when dragging left does.
  final int grows;
  final double min;
  final double max;
  final void Function(double width, {required bool commit}) onChanged;
  final VoidCallback onReset;

  /// How far either side of the edge the pointer catches it.
  static const tolerance = 6.0;

  @override
  State<_EdgeDrag> createState() => _EdgeDragState();
}

class _EdgeDragState extends State<_EdgeDrag> {
  double? _startX;
  double _startWidth = 0;
  double _last = 0;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: widget.x - _EdgeDrag.tolerance,
      top: kCardMargin,
      bottom: kCardMargin,
      width: 2 * _EdgeDrag.tolerance,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Measured from where the button went down, so the edge stays
          // under the pointer instead of lagging by the drag slop.
          dragStartBehavior: DragStartBehavior.down,
          onDoubleTap: widget.onReset,
          onHorizontalDragStart: (details) {
            _startX = details.globalPosition.dx;
            _startWidth = widget.width;
            _last = widget.width;
          },
          onHorizontalDragUpdate: (details) {
            final start = _startX;
            if (start == null) return;
            final next =
                (_startWidth +
                        widget.grows * (details.globalPosition.dx - start))
                    .clamp(widget.min, widget.max)
                    .roundToDouble();
            if (next == _last) return;
            _last = next;
            widget.onChanged(next, commit: false);
          },
          onHorizontalDragEnd: (_) {
            if (_startX == null) return;
            _startX = null;
            widget.onChanged(_last, commit: true);
          },
          onHorizontalDragCancel: () => _startX = null,
        ),
      ),
    );
  }
}
