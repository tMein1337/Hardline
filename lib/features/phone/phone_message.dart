// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../people/starting_chats.dart';
import '../../theme/theme_context.dart';
import '../chat/composer_target.dart';
import '../chat/reactions.dart';
import '../chat/timeline_provider.dart';
import '../chat/widgets/message_actions.dart';
import '../chat/widgets/reaction_picker.dart';
import '../common/context_card.dart';
import '../../l10n/l10n.dart';
import 'phone_layout.dart';
import 'phone_sheet.dart';
import '../common/emoji_text.dart';

/// The reactions a phone offers at once, before the full picker.
const kQuickReactions = ['👍', '❤️', '😂', '🎉', '😮', '👀'];

/// How far a message has to be swiped right to answer it.
const kSwipeToReply = 64.0;

/// A message on a phone: held down, it opens [showMessageSheet]; swiped to
/// the right, it is answered. The sheet offers Reply too, so the swipe is
/// only a shortcut.
class PhoneMessageGestures extends ConsumerStatefulWidget {
  const PhoneMessageGestures({
    super.key,
    required this.original,
    required this.shown,
    required this.reactions,
    required this.child,
  });

  final Event original;
  final Event shown;
  final List<ReactionSummary> reactions;
  final Widget child;

  @override
  ConsumerState<PhoneMessageGestures> createState() =>
      _PhoneMessageGesturesState();
}

class _PhoneMessageGesturesState extends ConsumerState<PhoneMessageGestures> {
  double _dx = 0;
  bool _dragging = false;
  bool _held = false;

  bool get _canReply =>
      widget.original.status.isSent && !widget.original.redacted;

  Future<void> _open() async {
    if (widget.original.redacted) return;
    unawaited(HapticFeedback.mediumImpact());
    setState(() => _held = true);
    await showMessageSheet(
      context,
      original: widget.original,
      shown: widget.shown,
      reactions: widget.reactions,
    );
    if (mounted) setState(() => _held = false);
  }

  void _reply() {
    final thread = ComposerScope.threadOf(context);
    ref
        .read(composerTargetsProvider.notifier)
        .replyTo(
          widget.original,
          scope: thread == null
              ? null
              : composerScopeKey(widget.original.roomId!, threadRootId: thread),
        );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final progress = (_dx / kSwipeToReply).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: _open,
      onHorizontalDragStart: _canReply
          ? (_) => setState(() => _dragging = true)
          : null,
      onHorizontalDragUpdate: _canReply
          ? (details) {
              final next = (_dx + details.delta.dx).clamp(0.0, 96.0);
              if (_dx < kSwipeToReply && next >= kSwipeToReply) {
                unawaited(HapticFeedback.selectionClick());
              }
              setState(() => _dx = next);
            }
          : null,
      onHorizontalDragEnd: _canReply
          ? (_) {
              if (_dx >= kSwipeToReply) _reply();
              setState(() {
                _dx = 0;
                _dragging = false;
              });
            }
          : null,
      onHorizontalDragCancel: () => setState(() {
        _dx = 0;
        _dragging = false;
      }),
      child: Stack(
        children: [
          if (_dx > 0)
            Positioned(
              left: 12,
              top: 0,
              bottom: 0,
              child: Center(
                child: Opacity(
                  opacity: progress,
                  child: Icon(
                    Icons.reply,
                    size: 22,
                    color: progress >= 1 ? colors.accent : colors.textMuted,
                  ),
                ),
              ),
            ),
          AnimatedContainer(
            duration: _dragging
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(_dx, 0, 0),
            color: _held
                ? colors.accent.withValues(alpha: 0.16)
                : Colors.transparent,
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

/// What can be done with a message, in a sheet: reactions along the top,
/// then the actions the desktop puts in the hover bar and its "…" card.
Future<void> showMessageSheet(
  BuildContext context, {
  required Event original,
  required Event shown,
  required List<ReactionSummary> reactions,
}) {
  // Everything the actions need is taken now or from the sheet itself:
  // the message may scroll out of the list while the sheet is open, and its
  // context and ref go with it.
  final host = Navigator.of(context, rootNavigator: true).context;
  final thread = ComposerScope.threadOf(context);
  // Read when a reaction is sent, not before: the chat behind has its
  // timeline open by then anyway.
  final provider = timelineControllerProvider(original.roomId!);
  final container = ProviderScope.containerOf(context, listen: false);
  return showPhoneSheet<void>(
    host,
    builder: (sheetContext) => Column(
      key: const Key('message_sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (original.status.isSent)
          _QuickReactions(
            reactions: reactions,
            onPick: (key) {
              Navigator.of(sheetContext).pop();
              final summary = reactions.where((r) => r.key == key).firstOrNull;
              // Ours can be taken back all the same.
              if (summary?.myEventId == null &&
                  isHeldBack(host, original.roomId!)) {
                return;
              }
              final controller = container.read(provider);
              unawaited(
                summary == null
                    ? controller.react(original, key)
                    : controller.toggleReaction(original, summary),
              );
            },
            onMore: () async {
              Navigator.of(sheetContext).pop();
              if (isHeldBack(host, original.roomId!)) return;
              final key = await showReactionPicker(host, anchor: Rect.zero);
              if (key == null) return;
              await container.read(provider).react(original, key);
            },
          ),
        Flexible(
          child: Consumer(
            builder: (context, sheetRef, _) => ContextMenuCard(
              actions: messageSheetActions(
                host,
                sheetRef,
                original: original,
                shown: shown,
                thread: thread,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _QuickReactions extends StatelessWidget {
  const _QuickReactions({
    required this.reactions,
    required this.onPick,
    required this.onMore,
  });

  final List<ReactionSummary> reactions;
  final ValueChanged<String> onPick;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget button({
      required Key key,
      required Widget child,
      required String label,
      required VoidCallback onTap,
      bool mine = false,
    }) => Semantics(
      button: true,
      label: label,
      child: Material(
        color: mine
            ? colors.accent.withValues(alpha: 0.22)
            : colors.listItemHover,
        shape: const CircleBorder(),
        child: InkWell(
          key: key,
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox.square(
            dimension: kPhoneTouchTarget + 2,
            child: Center(child: child),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          spacing: 6,
          children: [
            for (final key in kQuickReactions)
              button(
                key: Key('message_sheet_react_$key'),
                label: key,
                mine: reactions.any((r) => r.key == key && r.mine),
                onTap: () => onPick(key),
                child: EmojiText(
                  key,
                  symbolsToo: true,
                  style: const TextStyle(fontSize: 22),
                ),
              ),
            button(
              key: const Key('message_sheet_react_more'),
              label: l10n.addReaction,
              onTap: onMore,
              child: Icon(
                Icons.add_reaction_outlined,
                size: 22,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
