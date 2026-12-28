// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../rooms/room_list_provider.dart';
import '../../rooms/widgets/room_avatar.dart';
import '../../../theme/theme_context.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// Spinner shown at the top of the list while older messages are fetched.
class HistoryLoader extends StatelessWidget {
  const HistoryLoader({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: context.colors.textMuted,
        ),
      ),
    ),
  );
}

/// Shown at the top of the list instead of [HistoryLoader] once fetching older
/// messages stopped by itself: after an error, or after many pages with
/// nothing to draw. [newer] is the same at the other end, below history that
/// was jumped to.
class HistoryResume extends StatelessWidget {
  const HistoryResume({super.key, required this.onPressed, this.newer = false});

  final bool newer;

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Center(
      child: TextButton(
        key: Key(newer ? 'history_resume_newer' : 'history_resume'),
        onPressed: onPressed,
        child: Text(newer ? l10n.loadNewerMessages : l10n.loadOlderMessages),
      ),
    ),
  );
}

/// The block at the very start of a room's history.
class ChannelWelcome extends StatelessWidget {
  const ChannelWelcome({super.key, required this.roomName, this.group});

  final String roomName;

  /// Set for a group chat, which starts with its picture and its name.
  final RoomHeader? group;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.metrics.contentPadding,
        32,
        context.metrics.contentPadding,
        16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (group case final group?)
            RoomAvatar(
              name: group.name,
              seed: group.id,
              mxcUri: group.avatarMxc,
              faces: group.faces,
              size: 68,
            )
          else
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: colors.elevatedSurface,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.tag, size: 40, color: colors.textHeader),
            ),
          const SizedBox(height: 12),
          EmojiText(
            group?.name ?? l10n.welcomeRoomName(roomName),
            style: context.text.title.copyWith(
              fontSize: context.text.sized(28),
            ),
          ),
          const SizedBox(height: 6),
          Text(l10n.beginningConversation, style: context.text.subtitle),
        ],
      ),
    );
  }
}
