// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../rooms/invites_provider.dart';
import '../../spaces/space_rail.dart';
import '../selection_providers.dart';
import 'dm_drag.dart';
import 'dock_button.dart';
import 'dock_entries_provider.dart';
import 'pin_zones.dart';
import 'pinned_dms.dart';
import 'space_order.dart';

/// The dock below its pin zone: the spaces, the chats somebody put among them,
/// and any invitations. Each can be dragged to another place, and what is
/// pinned back in.
class DockSpacesZone extends ConsumerStatefulWidget {
  const DockSpacesZone({super.key});

  @override
  ConsumerState<DockSpacesZone> createState() => _DockSpacesZoneState();
}

class _DockSpacesZoneState extends ConsumerState<DockSpacesZone> {
  /// Where they are laid out, to turn the pointer into a place.
  final _itemsKey = GlobalKey();

  /// The entry drawn as lifted. Until it is, all of it is still there.
  String? _lifted;

  /// Where the gap is drawn among them, if anywhere.
  int? _gap;

  /// The gap's place among them, while a drag is over.
  int? _slot;

  /// Whether the drag went here, rather than the dock coming to a pointer that
  /// rests: it slides in over the room card when a drag starts. See also
  /// [DragPointer.awayInList].
  bool _meant(DmDragData data) {
    final pointer = ref.read(dmDragProvider.notifier).pointer;
    return data.inList || data.from == PinZone.dock
        ? pointer.awayInList
        : pointer.away;
  }

  /// What stays while [data] is dragged. Not kept from the last build: a
  /// quick drag can be over before the next.
  List<DockItem> _staying(DmDragData data) => [
    for (final item in ref.read(dockListProvider).items)
      if (item.id != data.roomId) item,
  ];

  void _move(Offset at, DmDragData data) {
    if (!_meant(data)) return;
    ref.read(dmDragProvider.notifier).hoverSpaces();
    final box = _itemsKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final own = _ownPlace(data);
    final next = dockSlotAt(
      box.globalToLocal(at).dy,
      [for (final item in _staying(data)) dockItemHeight(item)],
      gap: _gap ?? own,
      gapHeight: own == null || _lifted == data.roomId
          ? kDockGapHeight
          : dockItemHeight(ref.read(dockListProvider).items[own]),
    );
    if (next != _slot) setState(() => _slot = next);
  }

  /// Where among the others the one being dragged was picked up; null for one
  /// that comes from anywhere else.
  int? _ownPlace(DmDragData? data) {
    if (data == null || !data.inList) return null;
    final at = ref
        .read(dockListProvider)
        .items
        .indexWhere((item) => item.id == data.roomId);
    return at < 0 ? null : at;
  }

  void _leave() {
    ref.read(dmDragProvider.notifier).leaveSpaces();
    if (_slot != null) setState(() => _slot = null);
  }

  void _accept(DmDragData data) {
    final staying = _staying(data);
    final slot = _slot;
    // Back in its place, nothing has changed. Moving it in front of the next
    // one would take it past a pinned space between them.
    if (!_meant(data) || slot == null || slot == _ownPlace(data)) {
      _leave();
      return;
    }
    setState(() => _slot = null);
    placeInDock(
      ref,
      data.roomId,
      before: slot < staying.length ? staying[slot].id : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(dockListProvider).items;
    final invites = ref.watch(spaceInvitesProvider).items;
    final drag = ref.watch(dmDragProvider);
    final data = drag?.data;
    _lifted = data != null && data.inList ? data.roomId : null;
    final openRoomId = ref.watch(selectedRoomIdProvider);

    return DragAutoScroll(
      child: DragTarget<DmDragData>(
        onMove: (details) => _move(details.offset, details.data),
        onLeave: (_) => _leave(),
        onAcceptWithDetails: (details) => _accept(details.data),
        builder: (context, candidates, _) {
          final hot = candidates.isNotEmpty && _slot != null;
          // Let go outside, a space of this list goes back to its place: that
          // stays open, unless the pin zone has a gap for it. A chat leaves
          // the dock, so its place closes.
          final gapAt = _gap = hot
              ? _slot
              : drag?.over == null && data?.space != null
              ? _ownPlace(data)
              : null;
          final gap = DockSlot(hot: hot, space: data?.isPeople == false);
          final items = <Widget>[];
          var visible = 0;
          for (final item in list) {
            final lifted = item.id == _lifted;
            // The same chat dragged here from elsewhere is not shown twice.
            if (!lifted && hot && item.id == data?.roomId) continue;
            if (!lifted) {
              if (gapAt == visible) items.add(gap);
              visible++;
            }
            items.add(switch (item.block) {
              final block? => DockBlockEntry(
                key: ValueKey(item.id),
                block: block,
                lifted: lifted,
              ),
              null => DockChatEntry(
                key: ValueKey(item.id),
                chat: item.chat!,
                selected: openRoomId == item.id,
              ),
            });
          }
          if (gapAt != null && gapAt >= visible) items.add(gap);
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              children: [
                if (items.isNotEmpty || _lifted != null) const DockRule(),
                Column(
                  key: _itemsKey,
                  mainAxisSize: MainAxisSize.min,
                  children: items,
                ),
                for (final invite in invites) SpaceInviteButton(invite: invite),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Puts the space or chat [id] in front of [before] below the dock's pin zone,
/// or last without one, and takes it out of that zone.
void placeInDock(WidgetRef ref, String id, {String? before}) {
  final blocks = [
    for (final block in ref.read(dockBlocksProvider).items) block[0].id,
  ];
  ref
      .read(spaceOrderProvider.notifier)
      .placeBefore(
        id,
        before,
        shown: [...blocks, ...ref.read(dockedChatsProvider)],
      );
  if (!blocks.contains(id)) ref.read(dockedChatsProvider.notifier).add(id);
  final pins = ref.read(pinnedDmsProvider.notifier);
  if (pins.isPinned(id)) pins.unpin(id);
}

/// The thin line between parts of the dock.
class DockRule extends StatelessWidget {
  const DockRule({super.key});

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
