// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../chat/backgrounds/background_picker.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/unread_badge.dart';
import '../../rooms/join_requests.dart';
import '../../rooms/widgets/join_request_list.dart';
import '../../rooms/widgets/room_menu.dart';
import '../../spaces/space_summary.dart';
import '../../spaces/widgets/space_picture.dart';
import '../selection_providers.dart';
import '../split_view.dart';
import 'dm_drag.dart';
import 'dock_entries_provider.dart';
import 'pinned_dms.dart';

/// Height of [space]'s entry in the dock, gap included.
double dockEntryHeight(SpaceSummary space) => space.depth > 0 ? 40 : 50;

/// Height of all entries of [block].
double dockBlockHeight(DockBlock block) =>
    block.items.fold(0, (sum, space) => sum + dockEntryHeight(space));

/// Height of a chat in the dock, and of the gap kept open for a drop there.
const kDockGapHeight = 50.0;

/// Height of [item] in the dock, with all that belongs to it.
double dockItemHeight(DockItem item) => switch (item.block) {
  final block? => dockBlockHeight(block),
  null => kDockGapHeight,
};

/// Where among entries of these [heights], stacked, something let go at [y]
/// belongs: past every entry whose middle is above. The entries from [gap] on
/// are drawn [gapHeight] lower, so that a pointer in the gap leaves it there.
int dockSlotAt(
  double y,
  List<double> heights, {
  int? gap,
  double gapHeight = kDockGapHeight,
}) {
  var top = 0.0;
  for (final (index, height) in heights.indexed) {
    if (index == gap) top += gapHeight;
    if (y < top + height / 2) return index;
    top += height;
  }
  return heights.length;
}

/// A space of the dock with the subspaces beneath it, to be dragged by its
/// own entry. While it is [lifted] only that stays, unseen: a [Draggable] has
/// to stay mounted until its drag ends.
class DockBlockEntry extends StatelessWidget {
  const DockBlockEntry({
    super.key,
    required this.block,
    required this.lifted,
    this.from,
  });

  final DockBlock block;
  final bool lifted;

  /// The pin zone it sits in, if any.
  final PinZone? from;

  @override
  Widget build(BuildContext context) {
    final space = block[0];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DmDraggable(
          key: Key('dock_space_drag_${space.id}'),
          data: DmDragData.ofSpace(space, from: from),
          child: DockEntry(space: space),
        ),
        if (!lifted)
          for (final inside in block.items.skip(1)) DockEntry(space: inside),
      ],
    );
  }
}

/// Whether the open chat has an entry of its own in the dock.
final _openChatInDockProvider = Provider<bool>((ref) {
  final open = ref.watch(selectedRoomIdProvider);
  return ref.watch(dockChatsProvider).items.any((chat) => chat.id == open);
});

/// A [DockButton] that goes to its space.
class DockEntry extends ConsumerWidget {
  const DockEntry({super.key, required this.space});

  final SpaceSummary space;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedId = ref.watch(selectedSpaceIdProvider);
    // It lights up unless the chat open in it has an entry of its own.
    final chatLit =
        space.id == selectedId && ref.watch(_openChatInDockProvider);
    return DockButton(
      key: Key('dock_${space.id}'),
      space: space,
      selected: space.id == selectedId && !chatLit,
      onTap: () => _open(ref),
      onSecondaryTap: space.isHome
          ? null
          : (button) => openSpaceMenu(button, space),
    );
  }

  /// Tapping Home while on Home goes back to its overview; tapping a space
  /// goes to it where you left it, or to its overview when that is a chat
  /// with an entry of its own, which is lit in its place.
  void _open(WidgetRef ref) {
    final view = ref.read(splitViewProvider.notifier);
    if (space.id == ref.read(selectedSpaceIdProvider) &&
        (space.isHome || space.isOther || ref.read(_openChatInDockProvider))) {
      view.showOverview();
    } else {
      view.showPlace(space.id);
    }
  }
}

/// One entry of the dock.
///
/// Grows a little under the pointer and names itself beside the dock. The
/// selected entry sits on a light neutral fill with a ring, never the accent:
/// the accent is for actions.
class DockButton extends ConsumerWidget {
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

  /// Given this button's own context, so that what opens can stay by it.
  final ValueChanged<BuildContext>? onSecondaryTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final size = dockEntryHeight(space) - 8;
    final radius = (shapes.cardRadius * 0.7).clamp(6.0, size / 2).toDouble();

    Widget face;
    if (space.isHome) {
      face = Icon(
        Icons.home_rounded,
        size: 20,
        color: selected ? colors.textHeader : colors.textMuted,
      );
    } else {
      face = SpacePicture(space: space, size: size, radius: radius);
    }

    return AppTooltip(
      side: TooltipSide.right,
      message: switch (ref.watch(spaceRequestCountProvider(space.id))) {
        0 => space.name,
        final asking => '${space.name}\n${l10n.requestsToJoinCount(asking)}',
      },
      // Holding one that can be dragged picks it up, and that names it.
      triggerMode: space.isHome || space.depth > 0
          ? null
          : TooltipTriggerMode.manual,
      child: Hoverable(
        onTap: onTap,
        onSecondaryTap: switch (onSecondaryTap) {
          final open? => () => open(context),
          null => null,
        },
        held: ref.watch(
          backgroundCardRoomProvider.select((id) => id == space.id),
        ),
        builder: (context, hovered) => SizedBox(
          height: dockEntryHeight(space),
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
                          ? colors.cardSelected
                          : space.isHome
                          ? (hovered ? colors.listItemHover : colors.railIdle)
                          : null,
                      shape: shapes.rounded(
                        radius,
                        selected
                            ? BorderSide(color: colors.textHeader, width: 2)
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
                  Positioned(
                    right: -7,
                    bottom: -6,
                    child: JoinRequestMark(
                      spaceId: space.id,
                      surface: colors.cardSurface,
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
