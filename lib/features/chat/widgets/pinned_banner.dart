// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../phone/phone_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../activity/activity_navigation.dart';
import '../../common/context_card.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/floating/shell_prefs.dart';
import '../../shell/split_view.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/floating/side_call.dart';
import '../../common/hoverable.dart';
import '../chat_prefs.dart';
import '../pinned_messages.dart';
import '../timeline_provider.dart';
import 'pinned_list.dart';
import 'reply_preview.dart';
import '../../../l10n/l10n.dart';

/// Pins or unpins [eventId] in [room], and says so when the server refuses.
///
/// True once the server has taken the change. The room's own list follows
/// only with the next sync, so it cannot tell yet.
Future<bool> pinOrReport(
  BuildContext context,
  Room room,
  String eventId, {
  required bool pinned,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final sent = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(sentPinsProvider.notifier);
  try {
    await sent.setPinned(room, eventId, pinned: pinned);
    return true;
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
    return false;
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
            builder: (context) => Hoverable(
              key: const Key('pinned_banner_list'),
              onTap: () => showPinnedMessages(context, widget.roomId),
              focusable: true,
              builder: (context, hovered) => AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: ShapeDecoration(
                  color: hovered ? colors.listItemHover : null,
                  shape: context.shapes.row(),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.list,
                      size: 16,
                      color: hovered ? colors.textHeader : colors.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      l10n.viewAllPins,
                      style: context.text.timestamp.copyWith(
                        fontWeight: FontWeight.w600,
                        color: hovered ? colors.textHeader : colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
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

/// Every pin in the room, newest first.
///
/// Where the room is the one the side card is about, that is the card's
/// "Pinned" tab: it stays open while the chat jumps from pin to pin. Elsewhere
/// (the classic layout, a chat in its own window, the second of two chats)
/// a card at the pointer shows the same list.
Future<void> showPinnedMessages(BuildContext context, String roomId) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (pinsGoToSideCard(context, container.read, roomId)) {
    await openPinnedTab(container);
    return;
  }
  await showContextCard<void>(
    context,
    width: 380,
    builder: (cardContext) => ContextCardSurface(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 460),
        child: PinnedMessagesList(
          roomId: roomId,
          // This card by name, not whatever is on top: a thread may have
          // opened over it by now.
          onJump: () {
            final route = ModalRoute.of(cardContext);
            if (route != null && route.isActive) {
              Navigator.of(cardContext).removeRoute(route);
            }
          },
        ),
      ),
    ),
  );
}

/// Whether the pins of [roomId] open in the side card's "Pinned" tab rather
/// than in a card at the pointer: in the floating layouts, in the main
/// window, for the room the side card is about, and while no call fills the
/// side card.
bool pinsGoToSideCard(
  BuildContext context,
  T Function<T>(ProviderListenable<T>) read,
  String roomId,
) =>
    context.shapes.floating &&
    // A phone has no side card: the pins open on their own there.
    !isPhoneLayout(context) &&
    ChatWindowScope.viewIdOf(context) == null &&
    read(activeRoomIdProvider) == roomId &&
    !(read(callInSideCardProvider) && read(callControllerProvider).isInCall);

/// Where the side card goes back to when the pins are put away: the tab it
/// showed before, and whether it was closed.
@immutable
class PinnedTabReturn {
  const PinnedTabReturn({
    required this.tab,
    required this.close,
    required this.chat,
    this.second,
  });

  /// Null when the card already showed the pins: closing then picks
  /// another tab.
  final SideTab? tab;
  final bool close;

  /// Whether the card showed the call's chat.
  final bool chat;

  /// What the second card showed: the pins, if opening swapped them out.
  final SideTab? second;
}

class PinnedTabReturnNotifier extends Notifier<PinnedTabReturn?> {
  @override
  PinnedTabReturn? build() {
    // Whoever leaves the pins by hand (another tab, the card closed) has
    // made the way back their own; a later toggle starts from there.
    ref.listen(shellPrefsProvider.select((prefs) => prefs.sideTab), (_, tab) {
      if (tab != SideTab.pinned) state = null;
    });
    ref.listen(sideCardShownProvider, (_, shown) {
      if (!shown) state = null;
    });
    return null;
  }

  void set(PinnedTabReturn? value) => state = value;
}

final pinnedTabReturnProvider =
    NotifierProvider<PinnedTabReturnNotifier, PinnedTabReturn?>(
      PinnedTabReturnNotifier.new,
    );

/// Opens the side card on its "Pinned" tab.
Future<void> openPinnedTab(ProviderContainer container) async {
  final shell = container.read(shellPrefsProvider.notifier);
  final before = container.read(shellPrefsProvider).sideTab;
  final second = container.read(shellPrefsProvider).secondTab;
  final wasOpen = container.read(sideCardShownProvider);
  final chat = container.read(sideChatShownProvider);
  // Already on the pins: the way back recorded when they were opened
  // still holds.
  final already = before == SideTab.pinned && wasOpen && !chat;
  if (!already) {
    container
        .read(pinnedTabReturnProvider.notifier)
        .set(
          PinnedTabReturn(
            tab: before == SideTab.pinned ? null : before,
            close: !wasOpen,
            chat: chat,
            second: second,
          ),
        );
  }
  container.read(sideChatShownProvider.notifier).set(false);
  await shell.showTab(SideTab.pinned);
  if (!wasOpen) await shell.setSideCard(open: true);
}

/// Puts the pins away again: the side card shows what it showed before they
/// were opened, or closes if it was closed.
///
/// If opening took the pins from the second card, the two swap back, so
/// both cards show what they did. Otherwise the pins leave the screen
/// rather than moving down into the second card: the earlier tab, if
/// that card has not taken it since, else another.
Future<void> closePinnedTab(ProviderContainer container) async {
  final shell = container.read(shellPrefsProvider.notifier);
  final back = container.read(pinnedTabReturnProvider);
  container.read(pinnedTabReturnProvider.notifier).set(null);
  final prefs = container.read(shellPrefsProvider);
  // Not the second card's tab, which may have been picked there since:
  // showing it here would swap the pins into that card.
  final earlier = back?.tab;
  final swapBack =
      earlier != null &&
      back?.second == SideTab.pinned &&
      prefs.secondTab == earlier;
  final tab = swapBack || (earlier != null && earlier != prefs.secondTab)
      ? earlier
      : SideTab.shown.firstWhere(
          (t) => t != SideTab.pinned && t != prefs.secondTab,
        );
  await shell.showTab(tab);
  if (back?.chat ?? false) {
    container.read(sideChatShownProvider.notifier).set(true);
  }
  if (back?.close ?? false) await shell.setSideCard(open: false);
}
