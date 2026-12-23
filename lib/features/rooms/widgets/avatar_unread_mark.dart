// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/unread_badge.dart';
import '../room_list_item.dart';

/// What is unread in [room], on the corner of its avatar: the number of new
/// messages, or a dot when it is only marked unread by hand.
///
/// Goes into the [Stack] that holds the avatar. [badge] and [dot] are how far
/// each sits in from the top right corner, as (right, top).
class AvatarUnreadMark extends StatelessWidget {
  const AvatarUnreadMark({
    super.key,
    required this.room,
    required this.badge,
    required this.dot,
    required this.surface,
    this.ringedBadge = true,
  });

  final RoomListItem room;
  final Offset badge;
  final Offset dot;

  /// What the avatar lies on: the ring that sets the mark off from it.
  final Color surface;

  /// Whether the number has that ring too, or only the dot.
  final bool ringedBadge;

  @override
  Widget build(BuildContext context) {
    if (room.notificationCount > 0) {
      return Positioned(
        right: badge.dx,
        top: badge.dy,
        child: UnreadBadge(
          count: room.notificationCount,
          borderColor: ringedBadge ? surface : null,
        ),
      );
    }
    if (!room.markedUnread) return const SizedBox.shrink();
    return Positioned(
      right: dot.dx,
      top: dot.dy,
      child: AppTooltip(
        message: l10n.markedUnread,
        // Holding the avatar opens the person, also on the dot.
        triggerMode: TooltipTriggerMode.manual,
        child: Container(
          key: Key('avatar_marked_unread_${room.id}'),
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: context.colors.unreadBadge,
            shape: BoxShape.circle,
            border: Border.all(color: surface, width: 2),
          ),
        ),
      ),
    );
  }
}
