// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import 'floating/dm_drag.dart';
import 'floating/floating_card.dart';
import 'floating/shell_prefs.dart';
import 'split_chat_area.dart';
import 'split_view.dart';
import '../common/emoji_text.dart';

/// How wide the zone at the right edge is until the chat is over it.
const _restingZoneWidth = 200.0;

/// How near the right edge the pointer has to come to drop a chat there.
const _rightCatchWidth = 240.0;

/// How far the pointer has to have gone for letting go to move the chat.
const _leastWay = 48.0;

/// A chat on its way to the other side, dragged by its header.
@immutable
class PaneDragData {
  const PaneDragData({
    required this.roomId,
    required this.name,
    required this.icon,
    required this.fromSecond,
  });

  final String roomId;
  final String name;
  final IconData icon;

  /// Whether it was lifted out of the second pane.
  final bool fromSecond;
}

/// What stands for a chat while it is dragged.
IconData paneDragIcon({required bool isDirect, required bool isGroup}) =>
    isDirect
    ? Icons.alternate_email
    : isGroup
    ? Icons.group_outlined
    : Icons.tag;

/// The drag that is running, and whether letting go now would move the chat.
@immutable
class PaneDragState {
  const PaneDragState(this.data, {this.over = false});

  final PaneDragData data;
  final bool over;
}

class PaneDragController extends Notifier<PaneDragState?> {
  final pointer = DragPointer();

  @override
  PaneDragState? build() {
    ref.onDispose(pointer.stop);
    return null;
  }

  void start(PaneDragData data) {
    state = PaneDragState(data);
    pointer.watch(() {
      if (ref.mounted) end();
    });
  }

  void hover(bool over) {
    final current = state;
    if (current == null || current.over == over) return;
    state = PaneDragState(current.data, over: over);
  }

  void end() {
    pointer.stop();
    state = null;
  }
}

/// Set while a chat is dragged by its header: the zone it can go to shows.
final paneDragProvider = NotifierProvider<PaneDragController, PaneDragState?>(
  PaneDragController.new,
);

/// How long the zones take to change, not at all with reduced motion.
Duration paneDragDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 180);

/// Makes [child], a chat's header, the handle that moves the chat to the
/// other side: by mouse after a few pixels, by touch after holding it.
class PaneDraggable extends ConsumerWidget {
  const PaneDraggable({super.key, required this.data, required this.child});

  final PaneDragData data;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Read now: the header may be gone before its pointer goes up.
    final drag = ref.read(paneDragProvider.notifier);
    final lifted = ref.watch(
      paneDragProvider.select((d) => d?.data.roomId == data.roomId),
    );
    Widget draggable({required bool touch, required Widget child}) =>
        DeviceDraggable<PaneDragData>(
          touch: touch,
          // As far as a button lets a click slip: the header is full of them.
          mouseSlop: kTouchSlop,
          onPick: drag.pointer.claimAt,
          // The bar's empty stretches drag too.
          hitTestBehavior: HitTestBehavior.opaque,
          data: data,
          maxSimultaneousDrags: 1,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: _PaneGhost(data: data),
          onDragStarted: () => drag.start(data),
          onDragEnd: (_) => drag.end(),
          child: child,
        );
    return MouseRegion(
      cursor: lifted ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) =>
            drag.pointer.noteDown(event.pointer, event.position),
        onPointerUp: (event) => drag.pointer.forget(event.pointer),
        onPointerCancel: (event) => drag.pointer.forget(event.pointer),
        child: draggable(
          touch: true,
          child: draggable(
            touch: false,
            child: Opacity(opacity: lifted ? 0.35 : 1, child: child),
          ),
        ),
      ),
    );
  }
}

/// What follows the pointer: the header, small.
class _PaneGhost extends StatelessWidget {
  const _PaneGhost({required this.data});

  final PaneDragData data;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Transform.translate(
      offset: const Offset(-40, -20),
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          key: const Key('pane_drag_ghost'),
          height: 48,
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: ShapeDecoration(
            color: colors.menuSurface,
            shape: context.shapes.rounded(
              null,
              BorderSide(color: colors.divider),
            ),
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
              Icon(data.icon, size: 20, color: colors.textMuted),
              const SizedBox(width: 8),
              Flexible(
                child: EmojiText(
                  data.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.title,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Over the chats while one is dragged: where it can go, and what that does.
class PaneDropZones extends ConsumerWidget {
  const PaneDropZones({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drag = ref.watch(paneDragProvider);
    if (drag == null) return const SizedBox.shrink();
    final split = ref.watch(splitViewProvider);
    final fraction = ref.watch(
      shellPrefsProvider.select((p) => p.splitFraction),
    );
    final PaneDragData(:fromSecond, :name) = drag.data;
    final hint = fromSecond
        ? l10n.openLeftAgain
        : split.isOpen
        ? l10n.tradePlaces
        : drag.over
        ? l10n.keepNameHere(name)
        : l10n.keepHere;

    return LayoutBuilder(
      builder: (context, constraints) {
        final total = constraints.maxWidth;
        final first = firstPaneWidth(total, fraction);
        // Where the chat would be, and where the pointer has to be for it.
        final (double left, double right) = fromSecond
            ? (0, first)
            : (first, total);
        final catchLeft = fromSecond || split.isOpen
            ? left
            : (total - _rightCatchWidth).clamp(left, total);
        // Until the chat is over it, a zone over an open chat is narrow.
        final shownLeft = fromSecond || split.isOpen || drag.over
            ? left
            : (total - _restingZoneWidth - kCardMargin).clamp(left, total);
        return Stack(
          children: [
            AnimatedPositioned(
              duration: paneDragDuration(context),
              curve: Curves.easeOutCubic,
              left: shownLeft + kCardMargin,
              width: right - shownLeft - 2 * kCardMargin,
              top: kCardMargin,
              bottom: kCardMargin,
              child: IgnorePointer(
                child: _Zone(over: drag.over, toLeft: fromSecond, hint: hint),
              ),
            ),
            Positioned(
              left: catchLeft,
              width: right - catchLeft,
              top: 0,
              bottom: 0,
              child: DragTarget<PaneDragData>(
                key: const Key('pane_drop_target'),
                hitTestBehavior: HitTestBehavior.translucent,
                // The header's own end lies in the zone: a click there that
                // slipped a little is not meant to move the chat.
                onMove: (details) {
                  final drag = ref.read(paneDragProvider.notifier);
                  final way = details.offset - drag.pointer.origin;
                  drag.hover(way.distance >= _leastWay);
                },
                onLeave: (_) =>
                    ref.read(paneDragProvider.notifier).hover(false),
                onAcceptWithDetails: (details) {
                  if (!(ref.read(paneDragProvider)?.over ?? false)) return;
                  final notifier = ref.read(splitViewProvider.notifier);
                  if (details.data.fromSecond) {
                    notifier.moveToFirst();
                  } else {
                    notifier.openBeside(details.data.roomId);
                  }
                },
                builder: (_, _, _) => const SizedBox.expand(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Zone extends StatelessWidget {
  const _Zone({required this.over, required this.toLeft, required this.hint});

  final bool over;
  final bool toLeft;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = over ? colors.textHeader : colors.textMuted;
    final body = Container(
      key: const Key('pane_drop_zone'),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      decoration: ShapeDecoration(
        color: colors.menuSurface.withValues(alpha: over ? 0.92 : 0.94),
        shape: context.shapes.rounded(
          null,
          over
              ? BorderSide(color: color.withValues(alpha: 0.7), width: 2)
              : BorderSide.none,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RotatedBox(
            quarterTurns: toLeft ? 2 : 0,
            child: Icon(Icons.view_sidebar_outlined, size: 26, color: color),
          ),
          const SizedBox(height: 10),
          EmojiText(
            hint,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: context.text.username.copyWith(color: color),
          ),
        ],
      ),
    );
    return over
        ? body
        : DashedOutline(
            shape: context.shapes.rounded(),
            color: color,
            child: body,
          );
  }
}
