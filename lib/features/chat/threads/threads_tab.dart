// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/matrix_tick_provider.dart';
import '../../../core/matrix/hardline_client.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../core/util/time_format.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../message_item.dart';
import '../timeline_provider.dart';
import '../composer_target.dart';
import '../jump_answer.dart';
import 'open_thread.dart';
import 'thread_summary.dart';
import 'thread_summary_row.dart';
import 'thread_view.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// How many threads one request to the server asks for.
const _threadPage = 50;

/// The room's threads as the server lists them, newest activity first.
///
/// Decrypted here, since a thread list of "Encrypted message" says nothing.
final threadRootsProvider = FutureProvider.autoDispose
    .family<List<Event>, String>((ref, roomId) async {
      ref.watch(roomsLoadedAnewProvider);
      final client = ref.watch(clientProvider);
      if (client case final HardlineClient client) {
        final started = client.onEncryptionStarted.listen(
          (_) => ref.invalidateSelf(),
        );
        ref.onDispose(started.cancel);
      }
      final room = client.getRoomById(roomId);
      if (room == null) return const [];
      final response = await client.getThreadRoots(
        roomId,
        include: Include.all,
        limit: _threadPage,
      );
      final roots = <Event>[];
      for (final raw in response.chunk) {
        var event = Event.fromMatrixEvent(raw, room);
        if (event.type == EventTypes.Encrypted && client.encryptionEnabled) {
          try {
            event = await client.encryption!.decryptRoomEvent(event);
          } catch (_) {
            // Shown as it is: still a thread, only without its text.
          }
        }
        roots.add(event);
      }
      return roots;
    });

/// The side card's Threads tab: the open thread, or the list of them.
class ThreadsTab extends ConsumerWidget {
  const ThreadsTab({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(openThreadsProvider)[roomId];
    if (open != null) {
      return ThreadView(
        key: ValueKey('${open.rootId}#${open.serial}'),
        roomId: roomId,
        rootId: open.rootId,
        autofocus: open.focus,
        onAutofocus: () => ref
            .read(openThreadsProvider.notifier)
            .focusTaken(roomId, open.serial),
        onBack: () => ref.read(openThreadsProvider.notifier).close(roomId),
      );
    }
    return _ThreadList(roomId: roomId);
  }
}

class _ThreadList extends ConsumerWidget {
  const _ThreadList({required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(timelineControllerProvider(roomId));
    final server = ref.watch(threadRootsProvider(roomId));

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final timeline = controller.liveTimeline;
        final entries = <String, (Event, ThreadSummary)>{};
        // What the server lists, then what this client has seen since.
        for (final root in server.value ?? const <Event>[]) {
          final summary = threadSummaryOf(root, timeline);
          if (summary != null) entries[root.eventId] = (root, summary);
        }
        for (final item in controller.liveItems) {
          if (item is! MessageItem) continue;
          final summary = item.thread;
          if (summary == null) continue;
          entries[item.original.eventId] = (item.original, summary);
        }
        final list = entries.values.toList()
          ..sort((a, b) => _lastActivity(b).compareTo(_lastActivity(a)));

        if (list.isEmpty) {
          if (server.isLoading) {
            return const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              server.hasError
                  ? l10n.couldNotLoadThreads
                  : l10n.noThreadsHereYet,
              textAlign: TextAlign.center,
              style: context.text.subtitle,
            ),
          );
        }

        return ListView(
          key: const Key('thread_list'),
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
          children: [
            for (final (root, summary) in list)
              _ThreadRow(root: root, summary: summary),
          ],
        );
      },
    );
  }

  static DateTime _lastActivity((Event, ThreadSummary) entry) =>
      entry.$2.latest?.originServerTs ?? entry.$1.originServerTs;
}

/// One thread in the list: who started it with what, and how it stands.
class _ThreadRow extends ConsumerWidget {
  const _ThreadRow({required this.root, required this.summary});

  final Event root;
  final ThreadSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final sender = root.senderFromMemoryOrFallback;
    final name = displaySafeName(sender.calcDisplayname());
    final text = threadSnippet(root) ?? l10n.message;
    final latest = summary.latest;

    return Hoverable(
      key: Key('thread_row_${root.eventId}'),
      onTap: () {
        answerIn(
          ref,
          composerScopeKey(root.roomId!, threadRootId: root.eventId),
          null,
        );
        ref.read(openThreadsProvider.notifier).open(root.roomId!, root.eventId);
      },
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: ShapeDecoration(
          color: hovered ? colors.listItemHover : null,
          shape: shapes.row(),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MxAvatar(
              name: name,
              seed: root.senderId,
              mxcUri: sender.avatarUrl?.toString(),
              size: 26,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: EmojiText(
                          name,
                          style: context.text.channelNameActive,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (latest != null)
                        Text(
                          formatRelativeTime(latest.originServerTs.toLocal()),
                          style: context.text.timestamp,
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  EmojiText(
                    text,
                    style: context.text.subtitle.copyWith(
                      color: colors.textPrimary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.forum_outlined,
                        size: 13,
                        color: colors.accent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        summary.count == 1
                            ? '1 reply'
                            : '${summary.count} replies',
                        style: context.text.timestamp.copyWith(
                          color: colors.textHeader,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (summary.participated) ...[
                        const SizedBox(width: 6),
                        Text(l10n.tookPart, style: context.text.timestamp),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
