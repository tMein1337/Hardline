// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../rooms/room_list_provider.dart';
import 'chat_windows.dart';
import 'floating/floating_card.dart';
import 'floating/side_card_button.dart';

/// What the main window shows where a chat was that is now in a window of
/// its own: a way to that window, and a way to bring the chat back.
///
/// The room stays selected here rather than the selection moving on, so
/// stepping through the room list, or coming back to this space, finds it
/// where it was.
class ChatInWindowNote extends ConsumerWidget {
  const ChatInWindowNote({super.key, required this.entry, this.onClose});

  final ChatWindowEntry entry;

  /// Set on the second of two chats side by side: closes the pane.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final windows = ref.read(chatWindowsProvider.notifier);
    final header = ref.watch(roomHeaderProvider(entry.roomId));
    final name = header == null
        ? ''
        : header.isDirect
        ? header.name
        : '#${header.name}';
    return Container(
      key: Key('chat_in_window_${entry.roomId}'),
      color: context.shapes.floating ? null : colors.timelineBackground,
      child: Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SizedBox(
                width: 320,
                child: FloatingCard(
                  radius: 16,
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.open_in_new,
                        size: 28,
                        color: colors.textMuted,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        l10n.chatInWindowNote(name),
                        style: context.text.channelNameActive.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        alignment: WrapAlignment.center,
                        children: [
                          CompactButton(
                            key: const Key('chat_window_note_show'),
                            label: l10n.showWindow,
                            primary: true,
                            onPressed: () => windows.show(entry.viewId),
                          ),
                          CompactButton(
                            key: const Key('chat_window_note_back'),
                            label: l10n.bringBackHere,
                            onPressed: () => windows.bringBack(entry.viewId),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // The buttons the chat's header had: the side card's (floating
          // layouts), which has nowhere else to be, and the pane's close.
          Positioned(
            top: kCardMargin + 6,
            right: kCardMargin + 6,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onClose case final close?)
                  IconButton(
                    key: const Key('split_close'),
                    tooltip: l10n.closeSplitChat,
                    iconSize: 18,
                    icon: Icon(Icons.close, color: colors.textMuted),
                    onPressed: close,
                  ),
                if (context.shapes.floating)
                  const SideCardButton(key: Key('chat_window_note_side_card')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact button (26 px, radius 8), as the design's rules have them in
/// rows and cards: [primary] in the accent colour for the one main action of
/// a card, the others neutral.
class CompactButton extends StatelessWidget {
  const CompactButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final background = primary
        ? colors.accent
        : colors.textPrimary.withValues(alpha: 0.06);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 26),
        fixedSize: const Size.fromHeight(26),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        backgroundColor: background,
        foregroundColor: primary ? colors.textOnAccent : colors.textPrimary,
        overlayColor: primary ? colors.textOnAccent : colors.textPrimary,
        textStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: primary ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      child: Text(label, maxLines: 1),
    );
  }
}
