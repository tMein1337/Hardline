// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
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
    return Container(
      key: Key('chat_in_window_${entry.roomId}'),
      color: colors.timelineBackground,
      child: Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.open_in_new, size: 40, color: colors.textFaint),
                  const SizedBox(height: 12),
                  Text(
                    l10n.chatInWindowNote,
                    style: context.text.subtitle,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton(
                        key: const Key('chat_window_note_show'),
                        onPressed: () => windows.show(entry.viewId),
                        child: Text(l10n.showWindow),
                      ),
                      OutlinedButton(
                        key: const Key('chat_window_note_back'),
                        onPressed: () => windows.bringBack(entry.viewId),
                        child: Text(l10n.bringBackHere),
                      ),
                    ],
                  ),
                ],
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
