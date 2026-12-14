// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../activity/activity_navigation.dart';
import '../../common/context_card.dart';
import '../../common/hoverable.dart';
import '../chat_prefs.dart';
import '../pinned_messages.dart';
import '../timeline_provider.dart';
import 'reply_preview.dart';
import '../../../l10n/l10n.dart';

/// Pins or unpins [eventId] in [room], and says so when the server refuses.
Future<void> pinOrReport(
  BuildContext context,
  Room room,
  String eventId, {
  required bool pinned,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await setPinned(room, eventId, pinned: pinned);
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          pinned
              ? l10n.couldNotPinMessage(error)
              : l10n.couldNotUnpinMessage(error),
        ),
      ),
    );
  }
}

/// The strip under the chat header naming a pinned message.
///
/// One message at a time, newest pin first. Clicking it jumps to that message
/// and moves the strip on to the next one, so clicking through it walks every
/// pin and comes back round. The list button at the end shows them all at
/// once. Nothing at all when the room has no pins, or the strip is switched
/// off in the chat settings.
class PinnedBanner extends ConsumerStatefulWidget {
  const PinnedBanner({super.key, required this.roomId});

  final String roomId;

  @override
  ConsumerState<PinnedBanner> createState() => _PinnedBannerState();
}

class _PinnedBannerState extends ConsumerState<PinnedBanner> {
  /// Which pin, counted from the newest.
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pins = ref.watch(pinnedMessagesProvider(widget.roomId));
    if (pins.isEmpty) return const SizedBox.shrink();
    final shown = ref.watch(chatPrefsProvider.select((p) => p.pinnedBanner));
    if (!shown) return const SizedBox.shrink();

    final order = pins.newestFirst;
    // A pin taken away under us: stay in range rather than show nothing.
    final index = _index % order.length;
    final eventId = order[index];
    final colors = context.colors;
    final floating = context.shapes.floating;

    return Container(
      key: const Key('pinned_banner'),
      decoration: BoxDecoration(
        color: floating ? null : colors.timelineBackground,
        border: floating
            ? Border(top: BorderSide(color: colors.divider))
            : Border(bottom: BorderSide(color: colors.dividerStrong)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: Hoverable(
              key: const Key('pinned_banner_next'),
              onTap: () {
                jumpToMessage(ref, widget.roomId, eventId);
                setState(() => _index = index + 1);
              },
              cursor: SystemMouseCursors.click,
              builder: (context, hovered) => AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: ShapeDecoration(
                  color: hovered ? colors.listItemHover : null,
                  shape: context.shapes.row(),
                ),
                child: Row(
                  children: [
                    Icon(Icons.push_pin, size: 16, color: colors.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            order.length == 1
                                ? l10n.pinnedMessage
                                : l10n.pinnedMessageIndexNumberOrderCount(
                                    index + 1,
                                    order.length,
                                  ),
                            style: context.text.timestamp.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          PinnedMessagePreview(
                            roomId: widget.roomId,
                            eventId: eventId,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Builder(
            builder: (context) => IconButton(
              key: const Key('pinned_banner_list'),
              tooltip: l10n.allPinnedMessages,
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.list, color: colors.textMuted),
              onPressed: () => showPinnedMessages(context, widget.roomId),
            ),
          ),
        ],
      ),
    );
  }
}

/// Who wrote a pinned message, and the first line of it.
///
/// Answered at once for a message in the loaded timeline; otherwise fetched,
/// since a pin is often much older than anything on screen.
class PinnedMessagePreview extends ConsumerWidget {
  const PinnedMessagePreview({
    super.key,
    required this.roomId,
    required this.eventId,
    this.maxLines = 1,
  });

  final String roomId;
  final String eventId;
  final int maxLines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(timelineControllerProvider(roomId));
    final loaded = controller.loadedDisplayEvent(eventId);
    if (loaded != null) return _line(context, loaded);
    return FutureBuilder<Event?>(
      future: controller.fetchEvent(eventId),
      builder: (context, snapshot) {
        final event = snapshot.data;
        if (event != null) return _line(context, event);
        return Text(
          snapshot.connectionState == ConnectionState.done
              ? l10n.messageNotAvailable
              : l10n.loading,
          style: context.text.timestamp.copyWith(fontStyle: FontStyle.italic),
          maxLines: 1,
        );
      },
    );
  }

  Widget _line(BuildContext context, Event event) {
    final colors = context.colors;
    final sender = event.senderFromMemoryOrFallback;
    final name = displaySafeName(sender.calcDisplayname());
    final base = context.text.timestamp;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$name: ',
            style: base.copyWith(
              color: colors.textHeader,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(
            text: event.redacted ? l10n.messageDeleted : messageSnippet(event),
            style: base.copyWith(color: colors.textMuted),
          ),
        ],
      ),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// Every pin in the room, newest first, as a card under the pointer.
Future<void> showPinnedMessages(BuildContext context, String roomId) =>
    showContextCard<void>(
      context,
      width: 380,
      builder: (context) => _PinnedList(roomId: roomId),
    );

class _PinnedList extends ConsumerWidget {
  const _PinnedList({required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pins = ref.watch(pinnedMessagesProvider(roomId));
    final colors = context.colors;
    final room = ref.watch(clientProvider).getRoomById(roomId);

    return ContextCardSurface(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: Column(
          key: const Key('pinned_list'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              child: Text(
                pins.ids.length == 1
                    ? l10n.pinnedMessage2
                    : l10n.idscountPinnedMessages(pins.ids.length),
                style: context.text.sectionHeader,
              ),
            ),
            if (pins.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Text(
                  l10n.nothingPinnedRoom,
                  style: context.text.timestamp.copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final id in pins.newestFirst)
                    _PinnedRow(
                      key: ValueKey(id),
                      roomId: roomId,
                      eventId: id,
                      onUnpin: pins.canEdit && room != null
                          ? () => pinOrReport(context, room, id, pinned: false)
                          : null,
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

class _PinnedRow extends ConsumerWidget {
  const _PinnedRow({
    super.key,
    required this.roomId,
    required this.eventId,
    required this.onUnpin,
  });

  final String roomId;
  final String eventId;
  final VoidCallback? onUnpin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    return Hoverable(
      onTap: () {
        Navigator.of(context).pop();
        jumpToMessage(ref, roomId, eventId);
      },
      cursor: SystemMouseCursors.click,
      builder: (context, hovered) => Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: ShapeDecoration(
          color: hovered ? colors.listItemHover : null,
          shape: context.shapes.row(),
        ),
        child: Row(
          children: [
            Expanded(
              child: PinnedMessagePreview(
                roomId: roomId,
                eventId: eventId,
                maxLines: 3,
              ),
            ),
            if (onUnpin case final unpin?)
              IconButton(
                key: Key('pinned_unpin_$eventId'),
                tooltip: l10n.unpin,
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.push_pin, color: colors.textMuted),
                onPressed: unpin,
              ),
          ],
        ),
      ),
    );
  }
}
