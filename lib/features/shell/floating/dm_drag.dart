// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../../rooms/room_list_item.dart';
import 'pinned_dms.dart';

/// A direct chat on its way to a pin zone.
@immutable
class DmDragData {
  const DmDragData({
    required this.roomId,
    required this.name,
    this.avatarMxc,
    this.from,
  });

  DmDragData.of(RoomListItem room, {this.from})
    : roomId = room.id,
      name = room.name,
      avatarMxc = room.avatarMxc;

  final String roomId;
  final String name;
  final String? avatarMxc;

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

class DmDragController extends Notifier<DmDragState?> {
  @override
  DmDragState? build() => null;

  void start(DmDragData data) => state = DmDragState(data);

  void hover(PinZone? zone) {
    final current = state;
    if (current == null || current.over == zone) return;
    state = DmDragState(current.data, over: zone);
  }

  /// Leaves [zone]; a later enter of the other zone has already moved on.
  void leave(PinZone zone) {
    if (state?.over == zone) hover(null);
  }

  void end() => state = null;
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
/// that zone, with Undo.
class DmDraggable extends ConsumerWidget {
  const DmDraggable({super.key, required this.data, required this.child});

  final DmDragData data;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Draggable<DmDragData>(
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
        if (data.from case final zone?) unpinWithUndo(context, ref, zone);
      },
      child: child,
    );
  }

  void unpinWithUndo(BuildContext context, WidgetRef ref, PinZone zone) {
    final pins = ref.read(pinsOf(zone).notifier);
    final index = ref.read(pinsOf(zone)).indexOf(data.roomId);
    if (index < 0) return;
    pins.unpin(data.roomId);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Text(l10n.unpinnedName(data.name)),
          action: SnackBarAction(
            label: l10n.undo,
            onPressed: () => pins.place(data.roomId, index),
          ),
        ),
      );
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
                MxAvatar(
                  name: data.name,
                  seed: data.roomId,
                  mxcUri: data.avatarMxc,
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
