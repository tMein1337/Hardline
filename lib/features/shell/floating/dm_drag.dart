// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../../core/matrix/group_chats.dart';
import '../../rooms/widgets/room_avatar.dart';
import '../../rooms/room_list_item.dart';
import 'pinned_dms.dart';
import '../../common/notice.dart';

/// A direct chat on its way to a pin zone.
@immutable
class DmDragData {
  const DmDragData({
    required this.roomId,
    required this.name,
    this.avatarMxc,
    this.faces = const [],
    this.from,
  });

  DmDragData.of(RoomListItem room, {this.from})
    : roomId = room.id,
      name = room.name,
      avatarMxc = room.avatarMxc,
      faces = room.faces;

  final String roomId;
  final String name;
  final String? avatarMxc;

  /// See [RoomListItem.faces].
  final List<GroupFace> faces;

  /// The zone it was lifted out of; null when it came from a room list.
  final PinZone? from;
}

/// The drag that is running, and the zone under it.
@immutable
class DmDragState {
  const DmDragState(this.data, {this.over});

  final DmDragData data;

  /// The zone the pointer is over, if any.
  final PinZone? over;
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

  /// The pointer carrying the drag.
  int? _pointer;

  /// Where that pointer went down.
  Offset origin = Offset.zero;

  /// Whether the drag's pointer was cancelled rather than let go.
  bool cancelled = false;

  void noteDown(int pointer, Offset position) => _downs[pointer] = position;

  void forget(int pointer) => _downs.remove(pointer);

  /// A drag is starting where a pointer went down: that pointer carries it.
  /// Both recognizers start a drag at the pointer's first position.
  void claimAt(Offset position) {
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
      if (event is PointerUpEvent || event is PointerCancelEvent) {
        stop();
        scheduleMicrotask(onUp);
      }
    };
    GestureBinding.instance.pointerRouter.addGlobalRoute(route);
  }

  void stop() {
    final route = _pointerUp;
    if (route == null) return;
    _pointerUp = null;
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
  }

  void hover(PinZone? zone) {
    final current = state;
    if (current == null || current.over == zone) return;
    state = DmDragState(current.data, over: zone);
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

/// Set while a direct chat is being dragged: both pin zones show, and a
/// hidden dock comes out for it.
final dmDragProvider = NotifierProvider<DmDragController, DmDragState?>(
  DmDragController.new,
);

/// Makes [child] a direct chat that can be dragged into a pin zone.
///
/// From a room list the row stays where it is, dimmed. From a pin zone it is
/// lifted out of it; let go anywhere but a zone, and it is unpinned from
/// that zone.
class DmDraggable extends ConsumerWidget {
  const DmDraggable({super.key, required this.data, required this.child});

  final DmDragData data;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Read now: the row may be rebuilt away before its pointer goes up.
    final drag = ref.read(dmDragProvider.notifier);
    // A mouse picks the chat up after a few pixels. A finger has to hold it
    // first, or every swipe through a scrolling list would start a drag.
    return Listener(
      onPointerDown: (event) =>
          drag.pointer.noteDown(event.pointer, event.position),
      onPointerUp: (event) => drag.pointer.forget(event.pointer),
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
      data: data,
      maxSimultaneousDrags: 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _DragGhost(data: data),
      childWhenDragging: data.from == null
          ? Opacity(opacity: 0.35, child: child)
          : const SizedBox.shrink(),
      onDragStarted: () => ref.read(dmDragProvider.notifier).start(data),
      onDragEnd: (_) => ref.read(dmDragProvider.notifier).end(),
      onDraggableCanceled: (_, _) {
        if (!context.mounted) return;
        if (ref.read(dmDragProvider.notifier).pointerCancelled) return;
        if (data.from case final zone?) _unpin(context, ref, zone);
      },
      child: child,
    );
  }

  void _unpin(BuildContext context, WidgetRef ref, PinZone zone) {
    if (!ref.read(pinsOf(zone)).contains(data.roomId)) return;
    ref.read(pinsOf(zone).notifier).unpin(data.roomId);
    Notices.maybeOf(context)?.done(l10n.unpinnedName(data.name));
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

  /// Told where the drag starts, before it does.
  final void Function(Offset position) onPick;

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
          onPick(position);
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
        onPick(position);
        return onStart(position);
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
    final alreadyThere =
        over != null && ref.watch(pinsOf(over)).contains(data.roomId);
    final (hint, active) = switch (over) {
      _ when alreadyThere => (l10n.moveHere, true),
      PinZone.dock when data.from == PinZone.top => (l10n.alsoPinToDock, true),
      PinZone.top when data.from == PinZone.dock => (l10n.alsoPinToTop, true),
      PinZone.dock => (l10n.pinToDock, true),
      PinZone.top => (l10n.pinToTop, true),
      null when data.from != null => (l10n.releaseToUnpin, false),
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
                RoomAvatar(
                  name: data.name,
                  seed: data.roomId,
                  mxcUri: data.avatarMxc,
                  faces: data.faces,
                  size: 30,
                ),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.username.copyWith(
                          fontSize: context.text.sized(13),
                          color: colors.textHeader,
                        ),
                      ),
                      Text(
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
