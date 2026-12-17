// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../common/app_tooltip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/chat_windows.dart';
import '../../shell/floating/side_card_button.dart';
import '../../rooms/room_list_provider.dart';
import '../../rooms/widgets/room_manage_dialog.dart';
import '../../voice/widgets/call_view_toggle.dart';
import 'chat_more_menu.dart';
import 'transfer_progress.dart';
import 'pinned_banner.dart';
import '../chat_prefs.dart';
import '../pinned_messages.dart';
import '../../voice/floating/pip_card.dart';
import '../../../l10n/l10n.dart';

/// Title bar of the chat column: room name, topic when there is one, the way
/// to the member list, and — in a room whose call we have joined — the switch
/// between the call and the conversation.
class ChatHeader extends ConsumerWidget {
  const ChatHeader({
    super.key,
    required this.header,
    this.onClose,
    this.onSwap,
  });

  final RoomHeader header;

  /// Set on the second of two chats side by side: closes it.
  final VoidCallback? onClose;

  /// Set on the second of two chats side by side: trades places with the
  /// first.
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final floating = context.shapes.floating;
    // With the strip under the header switched off, the pins are a button
    // away instead — never nowhere.
    final pinsButton =
        !ref.watch(pinnedMessagesProvider(header.id)).isEmpty &&
        !ref.watch(chatPrefsProvider.select((p) => p.pinnedBanner));

    return Container(
      height: context.metrics.headerHeight + (floating ? 8 : 0),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      // On a floating card the card is the surface.
      decoration: floating
          ? null
          : BoxDecoration(
              color: colors.timelineBackground,
              border: Border(bottom: BorderSide(color: colors.dividerStrong)),
            ),
      child: Row(
        children: [
          // Everything that describes the room, in a row of its own, so the
          // button after it is not one more thing competing for the width:
          // a long name with no topic still gets the whole of what is left.
          Expanded(
            child: Row(
              children: [
                Icon(
                  header.isDirect ? Icons.alternate_email : Icons.tag,
                  size: 22,
                  color: colors.textFaint,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    header.name,
                    style: context.text.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (header.isEncrypted) ...[
                  const SizedBox(width: 8),
                  // A padlock is only reassuring if you know what it claims.
                  // Saying it out loud also distinguishes "encrypted" from
                  // "verified", which the icon cannot.
                  AppTooltip(
                    message: l10n.messagesRoomEndEnd,
                    child: Icon(Icons.lock, size: 14, color: colors.success),
                  ),
                ],
                // Before the topic, and outside the `Expanded` that holds it:
                // a control that slides sideways as the topic is edited is a
                // control people stop trusting themselves to hit.
                // The floating layouts switch to the chat from the call's
                // control bar, so only the way back is offered here.
                if (context.shapes.floating)
                  BackToCallPill(roomId: header.id)
                else
                  CallViewToggle(roomId: header.id),
                if (header.topic.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  Container(width: 1, height: 20, color: colors.divider),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: Text(
                      header.topic.replaceAll('\n', ' '),
                      style: context.text.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
          // Who is in here. At the far end, where it stays put whatever the
          // name and the topic do. Not for a direct chat: that has one other
          // person in it and they are already in the title.
          //
          // The floating layouts show members in the side card instead, and
          // this button opens and closes it — for direct chats too, since the
          // card has other tabs.
          if (pinsButton)
            Builder(
              builder: (context) => IconButton(
                key: const Key('chat_header_pins'),
                tooltip: l10n.pinnedMessages,
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.push_pin_outlined, color: colors.textMuted),
                onPressed: () => showPinnedMessages(context, header.id),
              ),
            ),
          if (floating) const TransfersButton(),
          ChatMoreButton(roomId: header.id),
          // The side card is the main window's; a chat window has none.
          if (floating && !ChatWindowScope.of(context))
            const SideCardButton(key: Key('chat_header_side_card'))
          else if (!header.isDirect)
            IconButton(
              key: const Key('chat_header_members'),
              tooltip: l10n.members,
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.group_outlined, color: colors.textMuted),
              onPressed: () => RoomManageDialog.show(
                context,
                header.id,
                section: RoomManageSection.members,
              ),
            ),
          ..._windowButtons(context, ref),
          if (onSwap case final swap?)
            IconButton(
              key: const Key('split_swap'),
              tooltip: l10n.swapChats,
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.swap_horiz, color: colors.textMuted),
              onPressed: swap,
            ),
          if (onClose case final close?)
            IconButton(
              key: const Key('split_close'),
              tooltip: l10n.closeSplitChat,
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close, color: colors.textMuted),
              onPressed: close,
            ),
        ],
      ),
    );
  }

  /// In the main window, the way to a window of its own; in that window,
  /// keeping it on top and the way back.
  List<Widget> _windowButtons(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final windows = ref.read(chatWindowsProvider.notifier);
    final viewId = ChatWindowScope.viewIdOf(context);
    if (viewId == null) {
      if (!windows.supported) return const [];
      return [
        IconButton(
          key: const Key('chat_header_open_window'),
          tooltip: l10n.openInNewWindow,
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.open_in_new, color: colors.textMuted),
          onPressed: () => windows.open(header.id, roomName: header.name),
        ),
      ];
    }
    final onTop = ref.watch(
      chatWindowsProvider.select(
        (entries) => entries.any((e) => e.viewId == viewId && e.onTop),
      ),
    );
    return [
      IconButton(
        key: const Key('chat_window_on_top'),
        tooltip: l10n.alwaysOnTop,
        iconSize: 18,
        visualDensity: VisualDensity.compact,
        isSelected: onTop,
        icon: Icon(Icons.push_pin_outlined, color: colors.textMuted),
        selectedIcon: Icon(Icons.push_pin, color: colors.accent),
        onPressed: () => windows.setAlwaysOnTop(viewId, !onTop),
      ),
      IconButton(
        key: const Key('chat_window_back'),
        tooltip: l10n.backToMainWindow,
        iconSize: 18,
        visualDensity: VisualDensity.compact,
        icon: Icon(Icons.close_fullscreen, color: colors.textMuted),
        onPressed: () => windows.bringBack(viewId),
      ),
    ];
  }
}
