// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../common/app_tooltip.dart';
import 'package:flutter/material.dart';

import '../../theme/theme_context.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../rooms/directory/explore_rooms_card.dart';
import '../rooms/directory/room_directory.dart';
import '../rooms/invites_provider.dart';
import '../rooms/widgets/invite_card.dart';
import 'widgets/create_room_dialog.dart';
import 'widgets/join_space_dialog.dart';
import '../../l10n/l10n.dart';

/// A space somebody has invited this account to.
///
/// Drawn as the space it would become, ringed in the accent colour and badged,
/// so it reads as "not yours yet" rather than as one more space you are in.
/// Tapping opens the invitation, because 64 pixels of rail has nowhere to put
/// two buttons and the name of whoever sent it.
class SpaceInviteButton extends StatelessWidget {
  const SpaceInviteButton({super.key, required this.invite});

  final RoomInvite invite;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final metrics = context.metrics;

    return AppTooltip(
      side: TooltipSide.right,
      message: invite.inviterName == null
          ? l10n.invitationName(invite.name)
          : l10n.inviternameInvitedName(invite.inviterName!, invite.name),
      child: Hoverable(
        onTap: () => InviteDialog.show(context, invite),
        builder: (context, hovered) => SizedBox(
          height: metrics.railIconSize + 8,
          child: Center(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: metrics.railIconSize,
                  height: metrics.railIconSize,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(metrics.railIconRadius),
                    border: Border.all(
                      color: hovered
                          ? colors.accent
                          : colors.accent.withValues(alpha: 0.6),
                      width: 2,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(
                      metrics.railIconRadius - 2,
                    ),
                    child: MxAvatar(
                      name: invite.name,
                      seed: invite.roomId,
                      mxcUri: invite.avatarMxc,
                      size: metrics.railIconSize - 4,
                    ),
                  ),
                ),
                Positioned(
                  right: -3,
                  bottom: -3,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: colors.spaceRail,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.mail_outline,
                      size: 12,
                      color: colors.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Create one, or join one that exists.
///
/// Two buttons and a sentence each, rather than a menu: the app has no popup
/// menus anywhere (see `ThemeLibraryCard`), and the difference between making
/// a space and joining somebody else's is worth a sentence.
class AddSpaceDialog extends StatelessWidget {
  const AddSpaceDialog({super.key});

  static Future<void> show(BuildContext context) =>
      showDialog(context: context, builder: (_) => const AddSpaceDialog());

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.addSpace, style: context.text.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Choice(
              icon: Icons.add_circle_outline,
              title: l10n.createSpace,
              blurb: l10n.newSpaceOwnPut,
              onTap: () {
                Navigator.of(context).pop();
                CreateRoomDialog.show(context, kind: CreateKind.space);
              },
            ),
            const SizedBox(height: 8),
            _Choice(
              icon: Icons.travel_explore,
              title: l10n.joinSpace2,
              blurb: l10n.somebodyGaveAddressLike,
              onTap: () {
                Navigator.of(context).pop();
                JoinSpaceDialog.show(context);
              },
            ),
            const SizedBox(height: 8),
            _Choice(
              icon: Icons.public,
              title: l10n.explorePublicSpaces,
              blurb: l10n.browseSpacesServerAnother,
              onTap: () {
                Navigator.of(context).pop();
                showExploreRoomsCard(context, kind: DirectoryKind.spaces);
              },
            ),
            const SizedBox(height: 12),
            Text(
              l10n.invitationsArriveRailTheir,
              style: context.text.timestamp,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.title,
    required this.blurb,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String blurb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: hovered ? colors.listItemHover : colors.elevatedSurface,
          borderRadius: BorderRadius.circular(context.metrics.rowRadius * 3),
          border: Border.all(color: hovered ? colors.accent : colors.divider),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: colors.textMuted),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: context.text.username),
                  Text(blurb, style: context.text.timestamp),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
