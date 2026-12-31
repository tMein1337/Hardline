// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/matrix/plain_sends.dart';
import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../chat/chat_panel.dart';
import '../people/starting_chats.dart';
import '../rooms/room_list_provider.dart';
import 'floating/shell_prefs.dart';
import 'pane_drag.dart';
import 'selection_providers.dart';
import 'split_view.dart';

/// Neither of two chats side by side gets narrower than this; a window too
/// narrow for both splits what it has in half.
const kMinSplitPaneWidth = 320.0;

/// How wide the first of two chats is in [total], split at [fraction].
double firstPaneWidth(double total, double fraction) {
  if (total < 2 * kMinSplitPaneWidth) return total / 2;
  return (total * fraction).clamp(
    kMinSplitPaneWidth,
    total - kMinSplitPaneWidth,
  );
}

/// How far either side of the shared edge the pointer catches it.
const _edgeTolerance = 5.0;

/// The chat column: one chat, or two side by side (`split_view.dart`).
///
/// A chat keeps its state — scroll position, what is typed, a voice message
/// being recorded — when another opens or closes beside it and when it moves
/// to the other side, because its [GlobalKey] goes with it.
class SplitChatArea extends ConsumerStatefulWidget {
  const SplitChatArea({super.key, this.maxPaneWidth});

  /// How wide each chat may get, in an ultrawide window; null for no limit.
  final double? maxPaneWidth;

  @override
  ConsumerState<SplitChatArea> createState() => _SplitChatAreaState();
}

class _SplitChatAreaState extends ConsumerState<SplitChatArea> {
  var _firstKey = GlobalKey(debugLabel: 'chat');
  var _secondKey = GlobalKey(debugLabel: 'other chat');
  String? _firstRoom;
  String? _secondRoom;

  /// Swaps the keys when a room went from one side to the other.
  void _followRooms(String? first, String? second) {
    final toSecond =
        second != null && second == _firstRoom && second != _secondRoom;
    final toFirst =
        first != null &&
        first == _secondRoom &&
        first != _firstRoom &&
        first != second;
    if (toSecond || toFirst) {
      final key = _firstKey;
      _firstKey = _secondKey;
      _secondKey = key;
    }
    _firstRoom = first;
    _secondRoom = second;
  }

  Widget _limit(Widget child) {
    final max = widget.maxPaneWidth;
    if (max == null) return child;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: max),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final over = ref.watch(paneDragProvider.select((d) => d?.over ?? false));
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedOpacity(
          opacity: over ? 0.45 : 1,
          duration: paneDragDuration(context),
          child: _chats(context),
        ),
        const PaneDropZones(),
      ],
    );
  }

  Widget _chats(BuildContext context) {
    final split = ref.watch(splitViewProvider);
    _followRooms(ref.watch(selectedRoomIdProvider), split.roomId);
    final first = KeyedSubtree(key: _firstKey, child: const ChatPanel());
    final secondRoom = split.roomId;
    if (secondRoom == null) return _limit(first);

    // The room was left, or is gone: nothing to show beside the first. Not one
    // that is only loaded anew, as after ignoring somebody.
    final gone =
        knowsRooms(ref.watch(clientProvider)) &&
        ref.watch(roomHeaderProvider(secondRoom)) == null &&
        ref.watch(startingChatProvider(secondRoom)) == null;
    if (gone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(splitViewProvider).roomId == secondRoom) {
          ref.read(splitViewProvider.notifier).close();
        }
      });
      return _limit(first);
    }

    final notifier = ref.read(splitViewProvider.notifier);
    final second = KeyedSubtree(
      key: _secondKey,
      child: ChatPanel(
        roomId: secondRoom,
        onClose: notifier.close,
        onSwap: notifier.swap,
      ),
    );
    final fraction = ref.watch(
      shellPrefsProvider.select((p) => p.splitFraction),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final total = constraints.maxWidth;
        final firstWidth = firstPaneWidth(total, fraction);
        return Stack(
          key: const Key('split_chat_area'),
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: firstWidth,
              child: _Pane(
                key: const Key('split_pane_first'),
                second: false,
                roomId: _firstRoom,
                focused: !split.secondFocused,
                child: _limit(first),
              ),
            ),
            Positioned(
              left: firstWidth,
              right: 0,
              top: 0,
              bottom: 0,
              child: _Pane(
                key: const Key('split_pane_second'),
                second: true,
                roomId: secondRoom,
                focused: split.secondFocused,
                child: _limit(second),
              ),
            ),
            Positioned(
              left: firstWidth - 0.5,
              top: 0,
              bottom: 0,
              width: 1,
              child: ColoredBox(color: context.colors.dividerStrong),
            ),
            _SplitEdge(
              x: firstWidth,
              total: total,
              onChanged: (f, {required commit}) => ref
                  .read(shellPrefsProvider.notifier)
                  .update((p) => p.copyWith(splitFraction: f), commit: commit),
            ),
          ],
        );
      },
    );
  }
}

/// One of the two chats: a click anywhere in it gives it the focus, and the
/// one that has it is marked along its top edge.
///
/// The keyboard goes with it. A room opened in the other pane by a shortcut
/// or the search takes the keyboard out of this one, or the next message
/// would go to a chat that is no longer marked.
class _Pane extends ConsumerStatefulWidget {
  const _Pane({
    super.key,
    required this.second,
    required this.roomId,
    required this.focused,
    required this.child,
  });

  final bool second;
  final String? roomId;
  final bool focused;
  final Widget child;

  @override
  ConsumerState<_Pane> createState() => _PaneState();
}

class _PaneState extends ConsumerState<_Pane> {
  final _node = FocusNode(
    debugLabel: 'chat pane',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Set while something over the chat, such as the search, has the keyboard
  /// and will hand it back to this pane, which is no longer the active one.
  bool _refuse = false;

  @override
  void initState() {
    super.initState();
    if (!widget.focused) _dropKeyboardSoon();
  }

  @override
  void didUpdateWidget(_Pane old) {
    super.didUpdateWidget(old);
    if (widget.focused) {
      _refuse = false;
    } else if (old.focused || old.roomId != widget.roomId) {
      // Left, or given the chat that was in the other pane, keyboard and all.
      _dropKeyboardSoon();
    }
  }

  /// After the frame: when a chat moves to the other side, the field that has
  /// the keyboard has moved with it by then.
  void _dropKeyboardSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && !widget.focused) _dropKeyboard();
  });

  void _dropKeyboard() {
    if (_node.hasFocus) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    final kept = FocusScope.of(context).focusedChild;
    _refuse = kept != null && kept.ancestors.contains(_node);
  }

  void _onKeyboard(bool here) {
    if (!here) return;
    final split = ref.read(splitViewProvider);
    if (split.secondFocused == widget.second) return;
    // Still marked: the other pane became the active one just now.
    if (_refuse || widget.focused) {
      _refuse = false;
      FocusManager.instance.primaryFocus?.unfocus();
    } else {
      // Tab, say.
      ref.read(splitViewProvider.notifier).focus(second: widget.second);
    }
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focused = widget.focused;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) =>
          ref.read(splitViewProvider.notifier).focus(second: widget.second),
      child: Stack(
        children: [
          Positioned.fill(
            child: Focus(
              focusNode: _node,
              onFocusChange: _onKeyboard,
              child: SplitPaneScope(active: focused, child: widget.child),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 2,
            child: IgnorePointer(
              child: AnimatedOpacity(
                key: Key(focused ? 'split_focus_mark' : 'split_focus_none'),
                opacity: focused ? 1 : 0,
                duration: const Duration(milliseconds: 140),
                child: ColoredBox(color: context.colors.accent),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The edge between the two chats; dragging it moves the split, a double
/// click puts it back in the middle.
class _SplitEdge extends StatefulWidget {
  const _SplitEdge({
    required this.x,
    required this.total,
    required this.onChanged,
  });

  final double x;
  final double total;
  final void Function(double fraction, {required bool commit}) onChanged;

  @override
  State<_SplitEdge> createState() => _SplitEdgeState();
}

class _SplitEdgeState extends State<_SplitEdge> {
  double? _startX;
  double _startEdge = 0;
  double _last = 0;

  double _fractionAt(double edge) {
    final total = widget.total;
    if (total <= 0) return kDefaultSplitFraction;
    final min = total < 2 * kMinSplitPaneWidth
        ? 0.5
        : kMinSplitPaneWidth / total;
    final lo = min.clamp(kSplitRange.$1, 0.5);
    final hi = (1 - min).clamp(0.5, kSplitRange.$2);
    return (edge / total).clamp(lo, hi);
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: widget.x - _edgeTolerance,
      top: 0,
      bottom: 0,
      width: 2 * _edgeTolerance,
      child: MouseRegion(
        key: const Key('split_edge'),
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onDoubleTap: () =>
              widget.onChanged(kDefaultSplitFraction, commit: true),
          onHorizontalDragStart: (details) {
            _startX = details.globalPosition.dx;
            _startEdge = widget.x;
            _last = widget.x / widget.total;
          },
          onHorizontalDragUpdate: (details) {
            final start = _startX;
            if (start == null) return;
            final next = _fractionAt(
              _startEdge + details.globalPosition.dx - start,
            );
            if ((next - _last).abs() < 0.0005) return;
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
