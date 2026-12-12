// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../common/unread_badge.dart';
import '../../activity/widgets/user_context_menu.dart';
import '../../rooms/invites_provider.dart';
import '../../rooms/room_list_item.dart';
import '../../rooms/widgets/room_manage_dialog.dart';
import '../../spaces/space_rail.dart';
import '../../spaces/space_summary.dart';
import '../selection_providers.dart';
import 'dock_entries_provider.dart';
import 'floating_card.dart';
import 'shell_prefs.dart';

/// Width of the dock card.
const kDockWidth = 64.0;

/// The floating layouts' spaces dock: Home, Other rooms, the spaces, any
/// invitations, then pinning and adding a space at the bottom.
class SpaceDock extends ConsumerWidget {
  const SpaceDock({super.key, required this.fitContent});

  /// Information-rich: as tall as its entries rather than the full height.
  final bool fitContent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(dockEntriesProvider).items;
    final selectedId = ref.watch(selectedSpaceIdProvider);
    final invites = ref.watch(spaceInvitesProvider).items;
    final autoHide = ref.watch(
      shellPrefsProvider.select((p) => p.dockAutoHide),
    );

    final pinned = entries.where((e) => e.isHome || e.isOther);
    final dms = ref.watch(pinnedDockDmsProvider).items;
    final openRoomId = ref.watch(selectedRoomIdProvider);
    final spaces = entries.where((e) => !e.isHome && !e.isOther);

    Widget entry(SpaceSummary space) => DockButton(
      key: Key('dock_${space.id}'),
      space: space,
      // Home lights up unless one of its pinned chats is the one open.
      selected:
          space.id == selectedId &&
          !(space.isHome && dms.any((dm) => dm.id == openRoomId)),
      onTap: () => _onTap(ref, space.id, selectedId),
      onSecondaryTap: space.isHome || space.isOther
          ? null
          : () => RoomManageDialog.show(context, space.id),
    );

    final list = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: ListView(
        shrinkWrap: fitContent,
        padding: const EdgeInsets.symmetric(vertical: 10),
        children: [
          for (final space in pinned) entry(space),
          for (final dm in dms)
            _PinnedDmButton(
              key: Key('dock_dm_${dm.id}'),
              room: dm,
              selected: selectedId == kHomeSpaceId && openRoomId == dm.id,
            ),
          if (spaces.isNotEmpty) const _DockRule(),
          for (final space in spaces) entry(space),
          for (final invite in invites) SpaceInviteButton(invite: invite),
        ],
      ),
    );

    return FloatingCard(
      child: SizedBox(
        width: kDockWidth,
        child: Column(
          mainAxisSize: fitContent ? MainAxisSize.min : MainAxisSize.max,
          children: [
            if (fitContent) Flexible(child: list) else Expanded(child: list),
            const _DockRule(),
            _DockTool(
              key: const Key('dock_pin'),
              icon: autoHide ? Icons.push_pin_outlined : Icons.push_pin,
              label: autoHide ? 'Keep the spaces open' : 'Hide the spaces',
              active: !autoHide,
              onTap: () => ref
                  .read(shellPrefsProvider.notifier)
                  .update((p) => p.copyWith(dockAutoHide: !p.dockAutoHide)),
            ),
            _DockTool(
              icon: Icons.add,
              label: 'Add a space',
              onTap: () => AddSpaceDialog.show(context),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  /// Same as the legacy rail: tapping Home while on Home goes back to its
  /// overview; tapping a space goes to it where you left it.
  void _onTap(WidgetRef ref, String spaceId, String selectedId) {
    if (spaceId == selectedId &&
        (spaceId == kHomeSpaceId || spaceId == kOtherRoomsId)) {
      ref.read(selectedRoomIdsProvider.notifier).clear(spaceId);
      return;
    }
    ref.read(selectedSpaceIdProvider.notifier).select(spaceId);
  }
}

/// One entry of the dock.
///
/// Grows a little under the pointer and names itself beside the dock. The
/// selected entry sits on a light neutral fill with a ring, never the accent:
/// the accent is for actions.
class DockButton extends StatelessWidget {
  const DockButton({
    super.key,
    required this.space,
    required this.selected,
    required this.onTap,
    this.onSecondaryTap,
  });

  final SpaceSummary space;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final size = space.depth > 0 ? 32.0 : 42.0;
    final radius = (shapes.cardRadius * 0.7).clamp(6.0, size / 2).toDouble();

    Widget face;
    if (space.isHome || space.isOther) {
      face = Icon(
        space.isHome ? Icons.home_rounded : Icons.tag,
        size: 20,
        color: selected ? colors.textHeader : colors.textMuted,
      );
    } else {
      face = MxAvatar(
        name: space.name,
        seed: space.id,
        mxcUri: space.avatarMxc,
        size: size,
        borderRadius: BorderRadius.circular(radius),
      );
    }

    return AppTooltip(
      side: TooltipSide.right,
      message: space.name,
      child: Hoverable(
        onTap: onTap,
        onSecondaryTap: onSecondaryTap,
        builder: (context, hovered) => SizedBox(
          height: size + 8,
          child: Center(
            child: AnimatedScale(
              scale: hovered ? 1.1 : 1,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: size,
                    height: size,
                    alignment: Alignment.center,
                    decoration: ShapeDecoration(
                      color: selected
                          ? colors.listItemSelected
                          : (space.isHome || space.isOther)
                          ? (hovered ? colors.listItemHover : colors.railIdle)
                          : null,
                      shape: shapes.rounded(
                        radius,
                        selected
                            ? BorderSide(color: colors.textHeader, width: 2)
                            : space.isOther
                            ? BorderSide(color: colors.divider)
                            : BorderSide.none,
                      ),
                    ),
                    child: face,
                  ),
                  if (space.notificationCount > 0)
                    Positioned(
                      top: -5,
                      right: -7,
                      child: UnreadBadge(
                        count: space.notificationCount,
                        borderColor: colors.cardSurface,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A direct chat pinned to the dock: opens it under Home.
class _PinnedDmButton extends ConsumerWidget {
  const _PinnedDmButton({
    super.key,
    required this.room,
    required this.selected,
  });

  final RoomListItem room;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    const size = 42.0;
    return AppTooltip(
      side: TooltipSide.right,
      message: room.name,
      child: Hoverable(
        onTap: () {
          ref.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
          ref
              .read(selectedRoomIdsProvider.notifier)
              .select(spaceId: kHomeSpaceId, roomId: room.id);
        },
        onSecondaryTap: room.directUserId == null
            ? null
            : () => UserContextMenu.show(
                context,
                userId: room.directUserId!,
                displayName: room.name,
                avatarMxc: room.avatarMxc,
                roomId: room.id,
              ),
        builder: (context, hovered) => SizedBox(
          height: size + 8,
          child: Center(
            child: AnimatedScale(
              scale: hovered ? 1.1 : 1,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    decoration: selected
                        ? ShapeDecoration(
                            shape: context.shapes
                                .avatar(size + 4)
                                .copyWith(
                                  side: BorderSide(
                                    color: colors.textHeader,
                                    width: 2,
                                  ),
                                ),
                          )
                        : null,
                    padding: const EdgeInsets.all(2),
                    child: MxAvatar(
                      name: room.name,
                      seed: room.id,
                      mxcUri: room.avatarMxc,
                      size: size - 4,
                    ),
                  ),
                  if (room.notificationCount > 0)
                    Positioned(
                      top: -5,
                      right: -7,
                      child: UnreadBadge(
                        count: room.notificationCount,
                        borderColor: colors.cardSurface,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockTool extends StatelessWidget {
  const _DockTool({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return AppTooltip(
      side: TooltipSide.right,
      message: label,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: AnimatedScale(
            scale: hovered ? 1.1 : 1,
            duration: const Duration(milliseconds: 180),
            child: Container(
              width: 42,
              height: 32,
              decoration: ShapeDecoration(
                color: active || hovered ? colors.listItemHover : null,
                shape: shapes.rounded(
                  (shapes.cardRadius * 0.7).clamp(6.0, 16.0).toDouble(),
                ),
              ),
              child: Icon(
                icon,
                size: 18,
                color: active || hovered ? colors.textHeader : colors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockRule extends StatelessWidget {
  const _DockRule();

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 28,
      height: 1,
      margin: const EdgeInsets.symmetric(vertical: 6),
      color: context.colors.divider,
    ),
  );
}
