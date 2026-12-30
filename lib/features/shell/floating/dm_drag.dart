// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../../core/matrix/group_chats.dart';
import '../../rooms/room_list_item.dart';
import '../../spaces/space_summary.dart';
import '../../spaces/widgets/space_picture.dart';
import 'dock_chat_picture.dart';
import 'dock_entries_provider.dart';
import 'pinned_dms.dart';
import 'space_order.dart';
import '../../common/notice.dart';
import '../../common/emoji_text.dart';

/// A chat on its way into the dock or a pin zone, or a space on its way to
/// another place in the dock.
@immutable
class DmDragData {
  const DmDragData({
    required this.roomId,
    required this.name,
    this.avatarMxc,
    this.faces = const [],
    this.isPeople = true,
    this.from,
    this.inList = false,
    this.space,
  });

  DmDragData.of(RoomListItem room, {this.from, this.inList = false})
    : roomId = room.id,
      name = room.name,
      avatarMxc = room.avatarMxc,
      faces = room.faces,
      isPeople = room.isDirect,
      space = null;

  DmDragData.ofSpace(SpaceSummary this.space, {this.from})
    : roomId = space.id,
      name = space.name,
      avatarMxc = space.avatarMxc,
      faces = const [],
      isPeople = false,
      inList = from == null;

  final String roomId;
  final String name;
  final String? avatarMxc;

  /// See [RoomListItem.faces].
  final List<GroupFace> faces;

  /// Whether it is a direct or group chat, rather than a room or a space.
  final bool isPeople;

  /// The zone it was lifted out of; null when it came from a room list, or
  /// from below the dock's zone ([inList]).
  final PinZone? from;

  /// Whether it was lifted out from among the dock's spaces.
  final bool inList;

  /// The space being dragged; null for a chat.
  final SpaceSummary? space;
}

/// The drag that is running, and the zone under it.
@immutable
class DmDragState {
  const DmDragState(this.data, {this.over, this.overSpaces = false});

  final DmDragData data;

  /// The zone the pointer is over, if any.
  final PinZone? over;

  /// Whether the pointer is over the dock's spaces, among which it can be
  /// dropped.
  final bool overSpaces;
}

/// Which pointer carries a drag, and when it goes up.
///
/// The Draggable says when its drag ends, but only while it is mounted: one
/// rebuilt away mid-drag (the list re-sorted, the room was left) would leave
/// the zones out for good. So the pointer going up ends the drag too, once
/// the Draggable has seen it.
class DragPointer {
  PointerRoute? _pointerUp;

  /// Pointers down on something draggable, and where they went down.
  final _downs = <int, Offset>{};

  /// Where they are now.
  final _latest = <int, Offset>{};

  /// The pointer carrying the drag.
  int? _pointer;

  /// Where that pointer went down.
  Offset origin = Offset.zero;

  /// Whether the drag's pointer was cancelled rather than let go.
  bool cancelled = false;

  /// Where that pointer is, while the drag runs.
  final position = ValueNotifier<Offset?>(null);

  /// How far it has been from [origin].
  double farthest = 0;

  /// Whether it went anywhere. A finger that only held still did not drag.
  bool get moved => farthest > kTouchSlop;

  /// Whether it left the place it started from.
  bool get away => farthest > _kAway;

  /// How far up or down it has been from [origin].
  double _farthestUpDown = 0;

  /// Whether it went to another place in a list. Picking up a space can open
  /// the pin zone and push the dock down under a resting pointer; what that
  /// brings under it is not where anybody meant to drop. Once it has moved,
  /// a drop goes where the gap is drawn, also back at [origin].
  bool get awayInList => _farthestUpDown > _kAway || farthest > _kOut;

  static const _kAway = 25.0;

  /// Far enough to have been out of the dock.
  static const _kOut = 64.0;

  void _reach(Offset at) {
    farthest = math.max(farthest, (at - origin).distance);
    _farthestUpDown = math.max(_farthestUpDown, (at - origin).dy.abs());
  }

  /// The list has moved under it instead.
  void noteScroll() => _farthestUpDown = double.infinity;

  void noteDown(int pointer, Offset position) => _downs[pointer] = position;

  void forget(int pointer) {
    _downs.remove(pointer);
    _latest.remove(pointer);
  }

  /// A drag is starting where a pointer went down: that pointer carries it.
  /// Both recognizers start a drag at the pointer's first position.
  ///
  /// False while another drag runs: what it can be dropped on follows one.
  bool claimAt(Offset position) {
    if (_pointerUp != null) return false;
    origin = position;
    int? best;
    var bestDistance = double.infinity;
    for (final MapEntry(key: pointer, value: down) in _downs.entries) {
      final distance = (down - position).distanceSquared;
      if (distance < bestDistance) {
        best = pointer;
        bestDistance = distance;
      }
    }
    _pointer = best;
    // Not left to [watch]: what is under it hears of the drag before that.
    // A quick mouse may have gone all the way in the move that starts it.
    farthest = _farthestUpDown = 0;
    _reach(_latest[best] ?? position);
    return true;
  }

  /// Heard from the entry being dragged as well: that one hears of a move
  /// before what it is dragged over does.
  void noteMove(int pointer, Offset at) {
    if (_downs.containsKey(pointer)) _latest[pointer] = at;
    if (_pointerUp == null || pointer != _pointer) return;
    _reach(at);
    position.value = at;
  }

  /// Tells the drag that what is under its resting pointer has changed.
  void moveInPlace() {
    final at = position.value;
    final pointer = _pointer;
    if (at == null || pointer == null) return;
    GestureBinding.instance.pointerRouter.route(
      PointerMoveEvent(pointer: pointer, position: at, synthesized: true),
    );
  }

  void noteCancel(int pointer) {
    if (pointer == _pointer) cancelled = true;
  }

  /// Calls [onUp] just after the pointer that carries the drag is gone.
  void watch(VoidCallback onUp) {
    cancelled = false;
    stop();
    final pointer = _pointer;
    final route = _pointerUp = (event) {
      if (pointer != null && event.pointer != pointer) return;
      if (event is PointerMoveEvent) noteMove(event.pointer, event.position);
      if (event is PointerUpEvent || event is PointerCancelEvent) {
        stop();
        scheduleMicrotask(onUp);
      }
    };
    GestureBinding.instance.pointerRouter.addGlobalRoute(route);
    position.value = _latest[pointer];
  }

  void stop() {
    final route = _pointerUp;
    if (route == null) return;
    _pointerUp = null;
    position.value = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(route);
  }
}

class DmDragController extends Notifier<DmDragState?> {
  final pointer = DragPointer();

  /// Whether the drag's pointer was cancelled rather than let go: the window
  /// lost the mouse, or the system took the touch. That is no drop outside
  /// the zones, and unpins nothing.
  bool get pointerCancelled => pointer.cancelled;

  @override
  DmDragState? build() {
    ref.onDispose(pointer.stop);
    return null;
  }

  void start(DmDragData data) {
    state = DmDragState(data);
    pointer.watch(() {
      if (ref.mounted) end();
    });
    if (data.space == null && !data.inList) return;
    // Places have opened for it by then, and it may already be over one.
    WidgetsBinding.instance.addPostFrameCallback((_) => pointer.moveInPlace());
  }

  void hover(PinZone? zone) {
    final current = state;
    if (current == null || current.over == zone && !current.overSpaces) return;
    state = DmDragState(current.data, over: zone);
  }

  /// Over the dock's spaces, below its pin zone.
  void hoverSpaces() {
    final current = state;
    if (current == null || current.overSpaces) return;
    state = DmDragState(current.data, overSpaces: true);
  }

  void leaveSpaces() {
    if (state?.overSpaces ?? false) hover(null);
  }

  /// Leaves [zone]; a later enter of the other zone has already moved on.
  void leave(PinZone zone) {
    if (state?.over == zone) hover(null);
  }

  void end() {
    pointer.stop();
    state = null;
  }
}

/// Set while a chat or a space is being dragged: the pin zones it can go to
/// show, and a hidden dock comes out for it.
final dmDragProvider = NotifierProvider<DmDragController, DmDragState?>(
  DmDragController.new,
);

/// Makes [child] a chat that can be dragged into the dock or a pin zone, or a
/// space that can be dragged about the dock.
///
/// From a room list the row stays where it is, dimmed. From the dock or a pin
/// zone it is lifted out; let go anywhere but there, what was pinned is
/// unpinned from that zone, a chat among the spaces leaves the dock, and a
/// space goes back to its place.
class DmDraggable extends ConsumerWidget {
  const DmDraggable({
    super.key,
    required this.data,
    required this.child,
    this.whenDragging,
    this.ghost,
    this.onHeld,
    this.onClick,
    this.unpinsOutside = true,
    this.mouseSlop,
  });

  final DmDragData data;
  final Widget child;

  /// Shown in the place of [child] during the drag.
  final Widget? whenDragging;

  /// Follows the pointer; without one, a small card with the name and what
  /// letting go does.
  final Widget? ghost;

  /// A finger held it and let go without moving: what a long press does here.
  final VoidCallback? onHeld;

  /// A mouse let go without moving either: what a click does here. Needed
  /// where [mouseSlop] is less than a click may slip.
  final VoidCallback? onClick;

  /// Whether letting go away from every zone unpins what is pinned, and takes
  /// a chat out of the dock.
  final bool unpinsOutside;

  /// See [DeviceDraggable.mouseSlop]. Without one, a space takes as much as a
  /// click may slip, because clicking is what it is mostly for.
  final double? mouseSlop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Read now: the row may be rebuilt away before its pointer goes up.
    final drag = ref.read(dmDragProvider.notifier);
    // A mouse picks the chat up after a few pixels. A finger has to hold it
    // first, or every swipe through a scrolling list would start a drag.
    return Listener(
      onPointerDown: (event) =>
          drag.pointer.noteDown(event.pointer, event.position),
      onPointerMove: (event) =>
          drag.pointer.noteMove(event.pointer, event.position),
      onPointerUp: (event) => drag.pointer
        ..noteMove(event.pointer, event.position)
        ..forget(event.pointer),
      // Seen before the Draggable hears of it.
      onPointerCancel: (event) {
        drag.pointer.noteCancel(event.pointer);
        drag.pointer.forget(event.pointer);
      },
      child: _draggable(
        context,
        ref,
        touch: true,
        child: _draggable(context, ref, touch: false, child: child),
      ),
    );
  }

  Widget _draggable(
    BuildContext context,
    WidgetRef ref, {
    required bool touch,
    required Widget child,
  }) {
    return DeviceDraggable<DmDragData>(
      touch: touch,
      onPick: ref.read(dmDragProvider.notifier).pointer.claimAt,
      mouseSlop:
          mouseSlop ?? (data.space != null ? kTouchSlop : _kMouseDragSlop),
      data: data,
      maxSimultaneousDrags: 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: ghost ?? _DragGhost(data: data),
      childWhenDragging:
          whenDragging ??
          (data.from == null && !data.inList
              ? Opacity(opacity: 0.35, child: child)
              : const SizedBox.shrink()),
      onDragStarted: () => ref.read(dmDragProvider.notifier).start(data),
      onDragEnd: (_) {
        final drag = ref.read(dmDragProvider.notifier)..end();
        if (drag.pointer.moved || drag.pointerCancelled) return;
        touch ? onHeld?.call() : onClick?.call();
      },
      onDraggableCanceled: (_, _) {
        if (!context.mounted) return;
        final drag = ref.read(dmDragProvider.notifier);
        if (drag.pointerCancelled) return;
        if (!unpinsOutside) return;
        // Its subspaces fold away: the dock may have moved, not the pointer.
        // Nor did it if the zone opened above a chat that stands below it.
        if ((data.space != null || data.inList) && !drag.pointer.away) return;
        if (data.from case final zone?) _unpin(context, ref, zone);
        if (data.inList && data.space == null) _remove(context, ref);
      },
      child: child,
    );
  }

  void _unpin(BuildContext context, WidgetRef ref, PinZone zone) {
    if (!ref.read(pinsOf(zone)).contains(data.roomId)) return;
    ref.read(pinsOf(zone).notifier).unpin(data.roomId);
    Notices.maybeOf(context)?.done(l10n.unpinnedName(data.name));
  }

  void _remove(BuildContext context, WidgetRef ref) {
    if (!ref.read(dockedChatsProvider).contains(data.roomId)) return;
    ref.read(dockedChatsProvider.notifier).remove(data.roomId);
    Notices.maybeOf(context)?.done(l10n.removedFromDockName(data.name));
  }
}

/// A [Draggable] that only listens to the mouse, or only to touch and pens;
/// touch drags start after a long press.
class DeviceDraggable<T extends Object> extends Draggable<T> {
  const DeviceDraggable({
    super.key,
    required this.touch,
    required this.onPick,
    this.mouseSlop = _kMouseDragSlop,
    required super.child,
    required super.feedback,
    super.data,
    super.maxSimultaneousDrags,
    super.dragAnchorStrategy,
    super.childWhenDragging,
    super.onDragStarted,
    super.onDragEnd,
    super.onDraggableCanceled,
    super.hitTestBehavior,
  });

  final bool touch;

  /// How far a mouse has to move before a click becomes a drag.
  final double mouseSlop;

  /// Told where the drag starts, before it does; it does not if this is false.
  final bool Function(Offset position) onPick;

  static const _touchKinds = {
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    if (touch) {
      return DelayedMultiDragGestureRecognizer(supportedDevices: _touchKinds)
        ..onStart = (position) {
          if (!onPick(position)) return null;
          final drag = onStart(position);
          if (drag != null) HapticFeedback.selectionClick();
          return drag;
        };
    }
    return _SlopMultiDragGestureRecognizer(
        slop: mouseSlop,
        supportedDevices: {
          for (final kind in PointerDeviceKind.values)
            if (!_touchKinds.contains(kind)) kind,
        },
      )
      ..onStart = (position) {
        return onPick(position) ? onStart(position) : null;
      };
  }
}

/// What follows the pointer: the person, and what letting go here does.
class _DragGhost extends ConsumerWidget {
  const _DragGhost({required this.data});

  final DmDragData data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final over = ref.watch(dmDragProvider.select((s) => s?.over));
    final overSpaces = ref.watch(
      dmDragProvider.select((s) => s?.overSpaces ?? false),
    );
    final alreadyThere =
        over != null && ref.watch(pinsOf(over)).contains(data.roomId);
    final inDock =
        data.space != null ||
        ref.watch(dockChatsProvider).items.any((c) => c.id == data.roomId);
    final (hint, active) = switch (over) {
      _ when alreadyThere => (l10n.moveHere, true),
      _ when overSpaces && data.from == PinZone.dock => (
        l10n.unpinAndMoveHere,
        true,
      ),
      _ when overSpaces && inDock => (l10n.moveHere, true),
      _ when overSpaces => (l10n.addToDock, true),
      PinZone.dock when data.from == PinZone.top => (l10n.alsoPinToDock, true),
      PinZone.top when data.from == PinZone.dock => (l10n.alsoPinToTop, true),
      PinZone.dock => (l10n.pinToDock, true),
      PinZone.top => (l10n.pinToTop, true),
      null when data.from != null => (l10n.releaseToUnpin, false),
      null when data.space != null => (l10n.dropInDock, false),
      null when data.inList => (l10n.releaseToRemove, false),
      null when !data.isPeople => (l10n.dropInDock, false),
      null => (l10n.dropOnPinZone, false),
    };
    return Transform.translate(
      offset: const Offset(14, 10),
      child: Transform.rotate(
        angle: -2 * math.pi / 180,
        alignment: Alignment.topLeft,
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            key: const Key('dm_drag_ghost'),
            padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
            decoration: ShapeDecoration(
              color: colors.menuSurface,
              shape: StadiumBorder(side: BorderSide(color: colors.divider)),
              shadows: const [
                BoxShadow(
                  color: Color(0x99000000),
                  blurRadius: 40,
                  offset: Offset(0, 16),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (data.space case final space?)
                  SpacePicture(space: space, size: 30, radius: 9)
                else
                  DockChatPicture(
                    id: data.roomId,
                    name: data.name,
                    avatarMxc: data.avatarMxc,
                    isPeople: data.isPeople,
                    faces: data.faces,
                    size: 30,
                    radius: 9,
                  ),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EmojiText(
                        data.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.username.copyWith(
                          fontSize: context.text.sized(13),
                          color: colors.textHeader,
                        ),
                      ),
                      EmojiText(
                        hint,
                        key: const Key('dm_drag_hint'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.subtitle.copyWith(
                          fontSize: context.text.sized(11.5),
                          color: active ? colors.textPrimary : colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Scrolls the list around [child] while a drag is held near its edge, and
/// keeps the drag up to date when the list is scrolled or changes.
class DragAutoScroll extends ConsumerStatefulWidget {
  const DragAutoScroll({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<DragAutoScroll> createState() => _DragAutoScrollState();
}

class _DragAutoScrollState extends ConsumerState<DragAutoScroll>
    with SingleTickerProviderStateMixin {
  /// How close to the edge the pointer has to be.
  static const _reach = 32.0;

  /// Logical pixels per second, right at the edge or past it.
  static const _speed = 600.0;

  late final _pointer = ref.read(dmDragProvider.notifier).pointer;

  // Not `EdgeDraggingAutoScroller`: it animates, and a list that animates
  // takes no pointers, so nothing in it could be dropped on.
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  ScrollPosition? _list;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _pointer.position.addListener(_follow);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final list = Scrollable.of(context).position;
    if (list == _list) return;
    _list?.removeListener(_scrolled);
    _list = list..addListener(_scrolled);
  }

  @override
  void dispose() {
    _list?.removeListener(_scrolled);
    _pointer.position.removeListener(_follow);
    _ticker.dispose();
    super.dispose();
  }

  /// How fast to scroll for where the pointer is, up being negative.
  double get _pull {
    final at = _pointer.position.value;
    // Picked up near the edge, it has to go somewhere first.
    if (!_pointer.awayInList) return 0;
    final box = Scrollable.of(context).context.findRenderObject() as RenderBox?;
    if (at == null || box == null || !box.hasSize) return 0;
    final local = box.globalToLocal(at);
    // Beside the list the pointer is on its way somewhere else.
    if (local.dx < 0 || local.dx > box.size.width) return 0;
    if (local.dy < -2 * _reach || local.dy > box.size.height + 2 * _reach) {
      return 0;
    }
    final reach = math.min(_reach, box.size.height / 4);
    final above = (reach - local.dy) / reach;
    final below = (local.dy - box.size.height + reach) / reach;
    return above > 0
        ? -math.min(above, 1.0)
        : below > 0
        ? math.min(below, 1.0)
        : 0;
  }

  void _follow() {
    if (_pull == 0) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _scrolled() {
    if (_pointer.position.value == null) return;
    _pointer.noteScroll();
    _lookAgain();
  }

  void _lookAgain() {
    if (_pointer.position.value == null) return;
    // One that only slipped is not on its way to what opened under it.
    if (!_pointer.away && !_pointer.awayInList) return;
    // Something else is under the pointer once that is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pointer.moveInPlace();
    });
  }

  void _tick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    final position = Scrollable.of(context).position;
    final to = (position.pixels + _pull * _speed * seconds).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to == position.pixels) {
      // At the end, or nothing left to pull; the next move starts it again.
      if (seconds > 0) _ticker.stop();
      return;
    }
    position.jumpTo(to);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(dockPinsProvider, (_, _) => _lookAgain());
    ref.listen(dockListProvider, (_, _) => _lookAgain());
    return widget.child;
  }
}

/// A dashed outline in [shape], for the places a drop would land.
class DashedOutline extends StatelessWidget {
  const DashedOutline({
    super.key,
    required this.shape,
    required this.color,
    this.child,
  });

  final ShapeBorder shape;
  final Color color;
  final Widget? child;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(foregroundPainter: _DashPainter(shape, color), child: child);
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.shape, this.color);

  final ShapeBorder shape;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = shape.getOuterPath(
      (Offset.zero & size).deflate(0.75),
      textDirection: TextDirection.ltr,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color;
    for (final PathMetric metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 7) {
        canvas.drawPath(
          metric.extractPath(d, math.min(d + 4, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) =>
      old.color != color || old.shape != shape;
}

/// How far a mouse has to move with the button down before a click becomes
/// a drag. Flutter's own mouse slop is 1 px, which turns a slightly shaky
/// click into a drag.
const _kMouseDragSlop = 6.0;

class _SlopMultiDragGestureRecognizer extends MultiDragGestureRecognizer {
  _SlopMultiDragGestureRecognizer({required this.slop, super.supportedDevices})
    : super(debugOwner: null);

  final double slop;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _SlopPointerState(slop, event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'chat drag';
}

class _SlopPointerState extends MultiDragPointerState {
  _SlopPointerState(
    this.slop,
    super.initialPosition,
    super.kind,
    super.gestureSettings,
  );

  final double slop;

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > slop) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    starter(initialPosition);
  }
}
