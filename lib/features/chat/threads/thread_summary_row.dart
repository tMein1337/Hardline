// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../core/util/time_format.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../message_content.dart';
import 'open_thread.dart';
import 'thread_summary.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// "3 replies", the newest one and when: drawn under the root of a thread in
/// the room's list, and the way into the thread.
class ThreadSummaryRow extends ConsumerWidget {
  const ThreadSummaryRow({
    super.key,
    required this.root,
    required this.summary,
  });

  /// The root as first sent.
  final Event root;
  final ThreadSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final latest = summary.latest;
    final sender = latest?.senderFromMemoryOrFallback;
    final senderName = sender == null
        ? null
        : displaySafeName(sender.calcDisplayname());
    final snippet = latest == null ? null : threadSnippet(latest);

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Hoverable(
        key: Key('thread_summary_${root.eventId}'),
        onTap: () => openThread(
          context,
          ref,
          roomId: root.roomId!,
          rootId: root.eventId,
        ),
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: ShapeDecoration(
            color: hovered ? colors.listItemHover : colors.cardSelected,
            shape: shapes.row(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.forum_outlined, size: 15, color: colors.accent),
              const SizedBox(width: 6),
              Text(
                summary.count == 1 ? '1 reply' : '${summary.count} replies',
                style: context.text.timestamp.copyWith(
                  color: colors.textHeader,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (latest != null && senderName != null) ...[
                const SizedBox(width: 8),
                MxAvatar(
                  name: senderName,
                  seed: latest.senderId,
                  mxcUri: sender?.avatarUrl?.toString(),
                  size: 16,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: EmojiText(
                    snippet == null ? senderName : '$senderName: $snippet',
                    style: context.text.timestamp.copyWith(
                      color: hovered ? colors.textPrimary : colors.textMuted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatRelativeTime(latest.originServerTs.toLocal()),
                  style: context.text.timestamp,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One line of what [event] says, for a summary; null when there is nothing
/// readable (a file without caption, a message still encrypted).
String? threadSnippet(Event event) {
  final text = copyableText(event);
  if (text != null) return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (event.type == EventTypes.Message) {
    return switch (event.messageType) {
      MessageTypes.Image => l10n.image,
      MessageTypes.Video => l10n.video,
      MessageTypes.Audio => l10n.audio,
      MessageTypes.File => l10n.file,
      _ => null,
    };
  }
  if (event.type == EventTypes.Sticker) return l10n.sticker;
  return null;
}
