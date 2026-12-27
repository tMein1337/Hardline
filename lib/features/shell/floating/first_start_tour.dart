// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' show FlutterView;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../hotkeys/hotkey_keys.dart';
import '../../search/search_prefs.dart';
import 'shell_prefs.dart';

/// The first-start tour: a few cards, each pointing at the thing it explains.
///
/// It runs once, the first time the main window opens after somebody signed
/// in on this computer, and again from Settings › About. Everything but the
/// explained thing is dimmed and takes no clicks until the tour is over;
/// Skip or Esc ends it at any step.
enum TourStep {
  /// The space name in the room card: the dock with the other spaces.
  spaces,

  /// The dock's plus: joining or creating a space. The shell brings the dock
  /// out for it.
  join,

  /// Search in the room card: jumping to a room by its name.
  jump,

  /// The side card's tabs, or the button that opens the side card.
  sideCard,

  /// The composer's plus.
  attach,

  /// The settings button next to the account.
  settings,
}

const _prefsKey = 'first_start_tour_v1';
const _pending = 'pending';
const _done = 'done';

/// Remembers that the tour is still to be shown: called when the sign-in
/// screen comes up. Somebody already signed in when the tour was added never
/// passes through it, so updating does not bring the tour up; a first sign-in
/// on this computer does. Once the tour has run, it stays done.
Future<void> markFirstStartTour(SharedPreferences prefs) async {
  if (prefs.getString(_prefsKey) == null) {
    await prefs.setString(_prefsKey, _pending);
  }
}

/// Whether the tour has yet to run on this computer.
bool firstStartTourPending(SharedPreferences prefs) =>
    prefs.getString(_prefsKey) == _pending;

/// Called when the shell opens. Nothing remembered means nobody came through
/// the sign-in screen since the tour was added: somebody who was already
/// signed in. They know the app, so the tour is done for them, and signing
/// out and in again later (or a session that ran out) does not bring it up.
void settleFirstStartTour(SharedPreferences prefs) {
  if (prefs.getString(_prefsKey) == null) {
    prefs.setString(_prefsKey, _done).ignore();
  }
}

/// The step on screen, or null while the tour is not running.
class TourController extends Notifier<TourStep?> {
  @override
  TourStep? build() => null;

  void start() => state = TourStep.values.first;

  void next() {
    final step = state;
    if (step == null) return;
    if (step == TourStep.values.last) return finish();
    state = TourStep.values[step.index + 1];
  }

  void back() {
    final step = state;
    if (step == null || step.index == 0) return;
    state = TourStep.values[step.index - 1];
  }

  /// Done or skipped: either way it does not come back by itself.
  void finish() {
    state = null;
    final prefs = ref.read(prefsProvider);
    if (prefs.getString(_prefsKey) != _done) {
      prefs.setString(_prefsKey, _done).ignore();
    }
  }
}

final tourProvider = NotifierProvider<TourController, TourStep?>(
  TourController.new,
);

/// Where the targets of the tour are. Each [TourTarget] puts itself here
/// while it is mounted; the tour's card follows the one for its step. The
/// state only counts changes, so the card knows to look again.
class TourTargets extends Notifier<int> {
  final _entries = <_TourTargetState>[];
  bool _scheduled = false;

  @override
  int build() => 0;

  void _add(_TourTargetState target) {
    if (_entries.contains(target)) return;
    _entries.add(target);
    _changed();
  }

  void _remove(_TourTargetState target) {
    if (_entries.remove(target)) _changed();
  }

  /// Targets come and go while the tree is being built, where the card may
  /// not rebuild: it hears about them after the frame.
  void _changed() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (ref.mounted) state++;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The target the card points at for [step] in [view]: one that is on
  /// screen there, a main one before a stand-in. Null when none is: the
  /// card then stands on its own.
  ({LayerLink link, bool standIn, RenderBox? box, double radius})? find(
    TourStep step,
    FlutterView view,
  ) {
    _TourTargetState? best;
    for (final target in _entries) {
      if (!target.mounted || target.widget.step != step) continue;
      if (View.maybeOf(target.context) != view) continue;
      // Kept but not shown, like a page under the one on top.
      if (!TickerMode.getValuesNotifier(target.context).value.enabled) continue;
      // Not painted, like the closed side card's tabs: nothing to point at.
      if (target.link.leader == null) continue;
      if (best == null || (best.widget.standIn && !target.widget.standIn)) {
        best = target;
      }
    }
    if (best == null) return null;
    final box = best.context.findRenderObject();
    return (
      link: best.link,
      standIn: best.widget.standIn,
      box: box is RenderBox && box.attached && box.hasSize ? box : null,
      radius: best.widget.radius,
    );
  }
}

final tourTargetsProvider = NotifierProvider<TourTargets, int>(TourTargets.new);

/// Marks [child] as what the tour shows for [step]: [TourLayer] leaves it lit
/// while that step is on screen.
///
/// A [standIn] is only pointed at when the main target is not there: the
/// side card's button while the side card, with its tabs, is closed.
class TourTarget extends ConsumerStatefulWidget {
  const TourTarget({
    super.key,
    required this.step,
    required this.child,
    this.standIn = false,
    this.radius = 10,
  });

  final TourStep step;
  final bool standIn;

  /// The corners of [child], which the lit part follows.
  final double radius;
  final Widget child;

  @override
  ConsumerState<TourTarget> createState() => _TourTargetState();
}

class _TourTargetState extends ConsumerState<TourTarget> {
  final link = LayerLink();
  late final TourTargets _targets;

  @override
  void initState() {
    super.initState();
    _targets = ref.read(tourTargetsProvider.notifier).._add(this);
  }

  // Out of the list while taken out of the tree: the card may build in the
  // same frame, and looking up a deactivated element's ancestors throws.
  @override
  void deactivate() {
    _targets._remove(this);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _targets._add(this);
  }

  @override
  void dispose() {
    _targets._remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CompositedTransformTarget(link: link, child: widget.child);
}

/// Which side of its target the card sits on.
enum _Side { left, right, above, below }

/// Where the card goes for each step, after the design board: beside the
/// space name, the dock's plus and the settings button, below the search button, left of the
/// side card's tabs (below the button that stands in for them), above the
/// plus.
({Alignment target, Alignment card, _Side side, bool far}) _placement(
  TourStep step, {
  required bool standIn,
}) => switch (step) {
  TourStep.spaces => (
    target: Alignment.centerRight,
    card: Alignment.topLeft,
    side: _Side.right,
    far: false,
  ),
  TourStep.join => (
    target: Alignment.centerRight,
    card: Alignment.bottomLeft,
    side: _Side.right,
    far: true,
  ),
  TourStep.jump => (
    target: Alignment.bottomCenter,
    card: Alignment.topLeft,
    side: _Side.below,
    far: false,
  ),
  TourStep.sideCard when standIn => (
    target: Alignment.bottomCenter,
    card: Alignment.topRight,
    side: _Side.below,
    far: true,
  ),
  TourStep.sideCard => (
    target: Alignment.centerLeft,
    card: Alignment.topRight,
    side: _Side.left,
    far: false,
  ),
  TourStep.attach => (
    target: Alignment.topCenter,
    card: Alignment.bottomLeft,
    side: _Side.above,
    far: false,
  ),
  TourStep.settings => (
    target: Alignment.centerRight,
    card: Alignment.bottomLeft,
    side: _Side.right,
    far: true,
  ),
};

/// The keys that press a button.
final _presses = {
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.space,
};

/// Gap between the card and its target.
const _gap = 14.0;

/// How far along its edge the arrow's middle is, from the card's corner.
const _arrowAt = 28.0;
const _arrowSize = 12.0;
const kTourCardWidth = 300.0;

/// How dark the rest of the window is while the tour runs.
const kTourDim = 0.45;

/// Air between the target and the edge of the lit part.
const _holeMargin = 4.0;

const _glide = Duration(milliseconds: 280);

/// The handle on the window's left edge that says where the dock comes out.
const kDockHandleLeft = 3.0;
const kDockHandleSize = Size(4, 120);

/// The tour's mask and card, over the whole shell. The mask darkens
/// everything but the step's target and keeps clicks, hover and scrolling
/// from what is under it.
///
/// Which target is on screen only shows once it has been painted, so after
/// each frame it looks again, and moves when the answer changed: the side
/// card opening under the tour, say.
class TourLayer extends ConsumerStatefulWidget {
  const TourLayer({super.key, this.dockHandle = false});

  /// The dock's handle is on the left edge. The first step speaks of that
  /// edge, so the handle stays lit with the space name.
  final bool dockHandle;

  @override
  ConsumerState<TourLayer> createState() => _TourLayerState();
}

class _TourLayerState extends ConsumerState<TourLayer> {
  LayerLink? _shown;
  bool _recheckScheduled = false;
  late final TourTargets _targets;

  @override
  void initState() {
    super.initState();
    _targets = ref.read(tourTargetsProvider.notifier);
  }

  /// Whether nothing is open on top of the shell. A dialog or page there has
  /// the keyboard, not the tour under it.
  bool _onTop = true;

  // Runs when the layer is built, which may be with the tour running (the
  // window was the phone layout for a while, say), and when a page on top of
  // the shell opens or closes. No step changes then, but the keyboard is the
  // tour's again.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (_onTop && ref.read(tourProvider) != null) _moveFocus();
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  /// The keyboard is the tour's while it runs: Esc, and Tab between the
  /// card's buttons.
  final _scope = FocusScopeNode(debugLabel: 'first-start tour');

  /// What had the focus before, to get it back after.
  FocusNode? _returnTo;

  /// The tour is walked through by keyboard: a button of the card that goes
  /// had the focus, so Next on the new one gets it.
  bool _byKeyboard = false;

  void _onStep(TourStep? previous, TourStep? step) {
    _byKeyboard = previous != null && _scope.focusedChild != null;
    if (previous == null) {
      // The shell's own, not the whole app's: started from the settings, the
      // focus is still on that page, which is closing.
      _returnTo = FocusScope.of(context, createDependency: false).focusedChild;
    }
    _moveFocus();
  }

  void _moveFocus() {
    // After the frame: the chat gives up or takes back its focus in it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(tourProvider) != null) {
        if (_onTop && !_scope.hasFocus) _scope.requestFocus();
        return;
      }
      if (_returnTo case final node? when node.context?.mounted ?? false) {
        node.requestFocus();
      }
      _returnTo = null;
    });
  }

  /// The lit part, in this layer. Null while there is nothing to light.
  RRect? _hole;

  /// The target [_hole] is of.
  LayerLink? _holeOf;

  RRect? _holeFor(RenderBox? box, double radius) {
    final layer = context.findRenderObject();
    if (box == null || layer is! RenderBox || !layer.hasSize) return null;
    final at = layer.globalToLocal(box.localToGlobal(Offset.zero));
    return RRect.fromRectAndRadius(
      (at & box.size).inflate(_holeMargin),
      Radius.circular(radius + _holeMargin),
    );
  }

  /// Where the card would stand beside its target, unmoved.
  final _cardKey = GlobalKey();

  /// How far the card is moved to stay inside the window: a target near an
  /// edge of a narrow window would otherwise put part of the card, and its
  /// buttons, past it.
  Offset _nudge = Offset.zero;

  /// Looks again after the next frame, whatever was built in it: a target
  /// fading in or out (the room card in portrait, the side card's tabs)
  /// only gains or loses its leader frames after the change that started
  /// the fade, while nothing here rebuilds. One callback at a time, and none
  /// once the tour is over.
  void _scheduleRecheck() {
    if (_recheckScheduled) return;
    _recheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recheckScheduled = false;
      _recheck();
    });
  }

  void _recheck() {
    if (!mounted) return;
    final step = ref.read(tourProvider);
    if (step == null) return;
    final found = _targets.find(step, View.of(context));
    final now = found?.link;
    final hole = _holeFor(found?.box, found?.radius ?? 0);
    if (now != _shown || hole != _hole) {
      setState(() {
        _hole = hole;
        _holeOf = now;
      });
      return;
    }
    if (now != null) {
      final nudge = _fit();
      if (nudge != null && (nudge - _nudge).distance > 0.5) {
        setState(() => _nudge = nudge);
        return;
      }
    }
    _scheduleRecheck();
  }

  /// The move that keeps the card, as it was last painted, inside this
  /// layer. Null while either has not been laid out and painted.
  Offset? _fit() {
    final card = _cardKey.currentContext?.findRenderObject();
    final layer = context.findRenderObject();
    if (card is! RenderBox || layer is! RenderBox) return null;
    if (!card.attached || !card.hasSize || !layer.hasSize) return null;
    // The unmoved place: the key sits on the transform that does the moving,
    // whose own origin is not moved by it.
    final at = card.localToGlobal(Offset.zero, ancestor: layer);
    double fit(double start, double size, double room) {
      if (start < 0 || size >= room) return -start;
      if (start + size > room) return room - size - start;
      return 0;
    }

    return Offset(
      fit(at.dx, card.size.width, layer.size.width),
      fit(at.dy, card.size.height, layer.size.height),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<TourStep?>(tourProvider, _onStep);
    final step = ref.watch(tourProvider);
    if (step == null) {
      _shown = null;
      _hole = null;
      _holeOf = null;
      _nudge = Offset.zero;
      return const SizedBox.shrink();
    }
    ref.watch(tourTargetsProvider);
    // Opening or closing the side card changes what step 3 points at.
    ref.watch(sideCardShownProvider);
    final found = _targets.find(step, View.of(context));
    _shown = found?.link;
    _scheduleRecheck();

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): ref
            .read(tourProvider.notifier)
            .finish,
      },
      child: FocusScope(
        node: _scope,
        // Next has the focus again on every card: held down, Enter would run
        // through the whole tour.
        onKeyEvent: (_, event) =>
            event is KeyRepeatEvent && _presses.contains(event.logicalKey)
            ? KeyEventResult.handled
            : KeyEventResult.ignored,
        child: Stack(
          children: [
            Positioned.fill(
              child: _TourMask(
                hole: found == null ? null : _hole,
                target: _holeOf,
                dockHandle: widget.dockHandle && step == TourStep.spaces,
              ),
            ),
            if (found == null)
              // Nothing to point at (no chat open, say): the card on its own.
              Center(
                child: _TourCard(
                  key: Key('tour_card_${step.name}'),
                  step: step,
                  focusNext: _byKeyboard,
                ),
              )
            else
              _besideTarget(step, found.link, standIn: found.standIn),
          ],
        ),
      ),
    );
  }

  Widget _besideTarget(TourStep step, LayerLink link, {required bool standIn}) {
    final place = _placement(step, standIn: standIn);
    // The arrow's middle lines up with the target's middle.
    final along = place.far ? _arrowAt : -_arrowAt;
    final offset = switch (place.side) {
      _Side.right => Offset(_gap, along),
      _Side.left => Offset(-_gap, along),
      _Side.below => Offset(along, _gap),
      _Side.above => Offset(along, -_gap),
    };
    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: link,
        showWhenUnlinked: false,
        targetAnchor: place.target,
        followerAnchor: place.card,
        offset: offset,
        child: Transform.translate(
          key: _cardKey,
          offset: _nudge,
          child: _TourCard(
            key: Key('tour_card_${step.name}'),
            step: step,
            focusNext: _byKeyboard,
            // Moved off its place, the arrow would point past the target.
            arrow: _nudge == Offset.zero ? place.side : null,
            arrowFar: place.far,
          ),
        ),
      ),
    );
  }
}

/// The dark over the window, with the lit part cut out and ringed. The lit
/// part glides from one target to the next, and stays on a target that moves.
class _TourMask extends StatefulWidget {
  const _TourMask({
    required this.hole,
    required this.target,
    required this.dockHandle,
  });

  final RRect? hole;

  /// What [hole] is of: another one is glided to.
  final Object? target;
  final bool dockHandle;

  @override
  State<_TourMask> createState() => _TourMaskState();
}

class _TourMaskState extends State<_TourMask> with TickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: _glide);
  late final _move = AnimationController(
    vsync: this,
    duration: _glide,
    value: 1,
  );

  /// Where the lit part was when it set off for the target it is on now.
  RRect? _from;

  /// The lit part right now, on its way to [hole].
  RRect? _lit(RRect? hole) {
    final from = _from;
    if (hole == null || from == null) return hole;
    return RRect.lerp(from, hole, Curves.easeOutCubic.transform(_move.value));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _fade.value = 1;
      _move.value = 1;
    } else {
      _fade.forward();
    }
  }

  @override
  void didUpdateWidget(_TourMask old) {
    super.didUpdateWidget(old);
    if (widget.hole == null || old.hole == null) {
      _from = null;
    } else if (widget.target != old.target &&
        !MediaQuery.disableAnimationsOf(context)) {
      _from = _lit(old.hole);
      _move.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Screen readers skip what is under the mask, as the pointer does.
    return BlockSemantics(
      child: MouseRegion(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          child: AnimatedBuilder(
            animation: Listenable.merge([_fade, _move]),
            builder: (context, _) => CustomPaint(
              key: const Key('tour_mask'),
              size: Size.infinite,
              painter: _MaskPainter(
                hole: _lit(widget.hole),
                dockHandle: widget.dockHandle,
                shown: _fade.value,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MaskPainter extends CustomPainter {
  _MaskPainter({
    required this.hole,
    required this.dockHandle,
    required this.shown,
  });

  final RRect? hole;
  final bool dockHandle;

  /// From 0 to 1 as the mask fades in.
  final double shown;

  @override
  void paint(Canvas canvas, Size size) {
    // Black and white whatever the theme: it is light and dark, not a color.
    final dark = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    if (hole case final hole?) dark.addRRect(hole);
    if (dockHandle) {
      dark.addRRect(
        RRect.fromRectAndRadius(
          Offset(kDockHandleLeft, (size.height - kDockHandleSize.height) / 2) &
              kDockHandleSize,
          Radius.circular(kDockHandleSize.width / 2),
        ),
      );
    }
    canvas.drawPath(
      dark,
      Paint()..color = Colors.black.withValues(alpha: kTourDim * shown),
    );
    if (hole case final hole?) {
      canvas.drawRRect(
        hole.inflate(1),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.75 * shown)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_MaskPainter old) =>
      old.hole != hole || old.dockHandle != dockHandle || old.shown != shown;
}

class _TourCard extends ConsumerWidget {
  const _TourCard({
    super.key,
    required this.step,
    required this.focusNext,
    this.arrow,
    this.arrowFar = false,
  });

  final TourStep step;

  /// Whether Next takes the focus when the card appears.
  final bool focusNext;

  /// Which side of its target the card is on, so the arrow is on the
  /// opposite edge of the card. Null: no arrow.
  final _Side? arrow;

  /// The arrow sits near the far end of its edge (the bottom or the right)
  /// instead of near the start.
  final bool arrowFar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final text = context.text;
    final shapes = context.shapes;
    final tour = ref.read(tourProvider.notifier);
    final count = TourStep.values.length;
    final last = step == TourStep.values.last;
    ref.watch(tourTargetsProvider);
    final (title, body) = _words(
      step,
      ref,
      standIn:
          step == TourStep.sideCard &&
          ref
                  .read(tourTargetsProvider.notifier)
                  .find(step, View.of(context))
                  ?.standIn ==
              true,
    );
    final surface = colors.menuSurface.withValues(alpha: 1);
    final radius = (shapes.cardRadius * 0.85).clamp(4.0, 18.0).toDouble();

    final card = DecoratedBox(
      decoration: ShapeDecoration(
        color: surface,
        shape: shapes.rounded(radius, BorderSide(color: colors.cardBorder)),
        shadows: [
          BoxShadow(
            color: colors.scrim.withValues(alpha: 0.45),
            blurRadius: 40,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.tourStepOf(step.index + 1, count),
              style: text.timestamp.copyWith(
                fontSize: text.sized(11.5),
                fontWeight: FontWeight.w600,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              style: text.username.copyWith(
                fontSize: text.sized(14),
                color: colors.textHeader,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              body,
              style: text.timestamp.copyWith(
                fontSize: text.sized(12.5),
                color: colors.textMuted,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final s in TourStep.values)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 4, bottom: 10),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: s == step
                          ? colors.textHeader
                          : colors.textMuted.withValues(alpha: 0.35),
                    ),
                  ),
                const SizedBox(width: 4),
                // Long words or large text wrap the buttons onto a second
                // line rather than past the card's edge.
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (!last)
                        _TourButton(
                          key: const Key('tour_skip'),
                          label: l10n.tourSkip,
                          onTap: tour.finish,
                          kind: _ButtonKind.quiet,
                        ),
                      if (step.index > 0)
                        _TourButton(
                          key: const Key('tour_back'),
                          label: l10n.back,
                          onTap: tour.back,
                          kind: _ButtonKind.secondary,
                        ),
                      _TourButton(
                        key: const Key('tour_next'),
                        label: last ? l10n.done : l10n.tourNext,
                        onTap: tour.next,
                        autofocus: focusNext,
                        kind: _ButtonKind.primary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final side = arrow;
    Widget result = SizedBox(width: kTourCardWidth, child: card);
    if (side != null) {
      // A small square turned on its corner, half under the card's edge.
      const half = _arrowSize / 2;
      const inset = _arrowAt - half;
      final diamond = Transform.rotate(
        angle: 0.785398,
        child: Container(width: _arrowSize, height: _arrowSize, color: surface),
      );
      final positioned = switch (side) {
        _Side.right => Positioned(
          left: -half,
          top: arrowFar ? null : inset,
          bottom: arrowFar ? inset : null,
          child: diamond,
        ),
        _Side.left => Positioned(
          right: -half,
          top: arrowFar ? null : inset,
          bottom: arrowFar ? inset : null,
          child: diamond,
        ),
        _Side.below => Positioned(
          top: -half,
          left: arrowFar ? null : inset,
          right: arrowFar ? inset : null,
          child: diamond,
        ),
        _Side.above => Positioned(
          bottom: -half,
          left: arrowFar ? null : inset,
          right: arrowFar ? inset : null,
          child: diamond,
        ),
      };
      result = Stack(clipBehavior: Clip.none, children: [positioned, result]);
    }

    final reduceMotion = MediaQuery.of(context).disableAnimations;
    return Semantics(
      container: true,
      label: l10n.tourStepOf(step.index + 1, count),
      child: TweenAnimationBuilder<double>(
        // A fresh fade for every step.
        key: ValueKey(step),
        tween: Tween(begin: reduceMotion ? 1 : 0, end: 1),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Opacity(opacity: t, child: child),
        child: result,
      ),
    );
  }

  static (String, String) _words(
    TourStep step,
    WidgetRef ref, {
    required bool standIn,
  }) {
    switch (step) {
      case TourStep.spaces:
        return (l10n.tourSpacesTitle, l10n.tourSpacesBody);
      case TourStep.join:
        return (l10n.tourJoinTitle, l10n.tourJoinBody);
      case TourStep.jump:
        final keys = ref.watch(appHotkeysProvider);
        return (
          l10n.tourJumpTitle,
          l10n.tourJumpBody(
            hotkeyLabel(keys[AppHotkey.searchEverywhere]!),
            hotkeyLabel(keys[AppHotkey.previousRoom]!),
            hotkeyLabel(keys[AppHotkey.nextRoom]!),
          ),
        );
      case TourStep.sideCard:
        return (
          l10n.tourSideCardTitle,
          standIn ? l10n.tourSideCardClosedBody : l10n.tourSideCardBody,
        );
      case TourStep.attach:
        return (l10n.tourAttachTitle, l10n.tourAttachBody);
      case TourStep.settings:
        return (
          l10n.tourSettingsTitle,
          l10n.tourSettingsBody(
            '${l10n.settings} › ${l10n.appearance}',
            '${l10n.settings} › ${l10n.about}',
          ),
        );
    }
  }
}

enum _ButtonKind { primary, secondary, quiet }

/// The tour card's small buttons: orange only for the one that goes on.
class _TourButton extends StatelessWidget {
  const _TourButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.kind,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback onTap;
  final _ButtonKind kind;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    return Hoverable(
      onTap: onTap,
      focusable: true,
      autofocus: autofocus,
      builder: (context, hovered) {
        final (fill, ink) = switch (kind) {
          _ButtonKind.primary => (
            hovered
                ? Color.lerp(colors.accent, colors.textHeader, 0.12)!
                : colors.accent,
            colors.textOnAccent,
          ),
          _ButtonKind.secondary => (
            hovered
                ? colors.listItemHover
                : colors.textHeader.withValues(alpha: 0.06),
            colors.textHeader,
          ),
          _ButtonKind.quiet => (
            hovered ? colors.listItemHover : Colors.transparent,
            colors.textMuted,
          ),
        };
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: fill,
            shape: context.shapes.rounded(8),
          ),
          child: Text(
            label,
            style: text.timestamp.copyWith(
              fontSize: text.sized(12.5),
              fontWeight: kind == _ButtonKind.primary
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: ink,
            ),
          ),
        );
      },
    );
  }
}
