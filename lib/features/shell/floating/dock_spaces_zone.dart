// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../rooms/invites_provider.dart';
import '../../spaces/space_rail.dart';
import 'dm_drag.dart';
import 'dock_button.dart';
import 'dock_entries_provider.dart';
import 'pin_zones.dart';
import 'pinned_dms.dart';
import 'space_order.dart';

/// The spaces of the dock below its pin zone, and any invitations: each space
/// can be dragged to another place, and a pinned one back in.
class DockSpacesZone extends ConsumerStatefulWidget {
  const DockSpacesZone({super.key});

  @override
  ConsumerState<DockSpacesZone> createState() => _DockSpacesZoneState();
}

class _DockSpacesZoneState extends ConsumerState<DockSpacesZone> {
  /// Where the spaces are laid out, to turn the pointer into a place.
  final _itemsKey = GlobalKey();

  /// The space drawn as lifted. Until it is, all of it is still there.
  String? _lifted;

  /// Where the gap is drawn among them, if anywhere.
  int? _gap;

  /// The gap's place among them, while a drag is over.
  int? _slot;

  /// See [DragPointer.awayInList].
  bool get _meant => ref.read(dmDragProvider.notifier).pointer.awayInList;

  /// The spaces that stay while [data] is dragged. Not kept from the last
  /// build: a quick drag can be over before the next.
  List<DockBlock> _staying(DmDragData data) => [
    for (final block in ref.read(dockSpacesProvider).items)
      if (block[0].id != data.roomId) block,
  ];

  void _move(Offset at, DmDragData data) {
    // A target hears of drags it does not take as well.
    if (data.space == null || !_meant) return;
    ref.read(dmDragProvider.notifier).hoverSpaces();
    final box = _itemsKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final own = _ownPlace(data);
    final next = dockSlotAt(
      box.globalToLocal(at).dy,
      [for (final block in _staying(data)) dockBlockHeight(block)],
      gap: _gap ?? own,
      gapHeight: own == null || _lifted == data.roomId
          ? kDockGapHeight
          : dockBlockHeight(ref.read(dockSpacesProvider).items[own]),
    );
    if (next != _slot) setState(() => _slot = next);
  }

  /// Where among the others the space being dragged was picked up; null for
  /// one that comes from the pin zone.
  int? _ownPlace(DmDragData? data) {
    final id = data?.space?.id;
    final at = ref
        .read(dockSpacesProvider)
        .items
        .indexWhere((block) => block[0].id == id);
    return at < 0 ? null : at;
  }

  void _leave() {
    ref.read(dmDragProvider.notifier).leaveSpaces();
    if (_slot != null) setState(() => _slot = null);
  }

  void _accept(DmDragData data) {
    final staying = _staying(data);
    final slot = _slot ?? staying.length;
    // Back in its place, nothing has changed. Moving it in front of the next
    // one would take it past a pinned space between them.
    if (!_meant || slot == _ownPlace(data)) {
      _leave();
      return;
    }
    setState(() => _slot = null);
    placeSpace(
      ref,
      data.roomId,
      before: slot < staying.length ? staying[slot][0].id : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final blocks = ref.watch(dockSpacesProvider).items;
    final invites = ref.watch(spaceInvitesProvider).items;
    final drag = ref.watch(dmDragProvider);
    final dragged = _lifted = drag?.data.space?.id;

    return DragAutoScroll(
      child: DragTarget<DmDragData>(
        onWillAcceptWithDetails: (details) => details.data.space != null,
        onMove: (details) => _move(details.offset, details.data),
        onLeave: (_) => _leave(),
        onAcceptWithDetails: (details) => _accept(details.data),
        builder: (context, candidates, _) {
          final hot = candidates.isNotEmpty && _slot != null;
          // Let go outside, a space of this list goes back to its place: that
          // stays open, unless the pin zone has a gap for it.
          final gapAt = _gap = hot
              ? _slot
              : drag?.over == null
              ? _ownPlace(drag?.data)
              : null;
          final gap = DockSlot(hot: hot, space: true);
          final items = <Widget>[];
          var visible = 0;
          for (final block in blocks) {
            final lifted = block[0].id == dragged;
            if (!lifted) {
              if (gapAt == visible) items.add(gap);
              visible++;
            }
            items.add(
              DockBlockEntry(
                key: ValueKey(block[0].id),
                block: block,
                lifted: lifted,
              ),
            );
          }
          if (gapAt != null && gapAt >= visible) items.add(gap);
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              children: [
                if (items.isNotEmpty || dragged != null) const DockRule(),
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

/// Puts the space [id] in front of [before] in the list of spaces, or last
/// without one, and takes it out of the pin zone.
void placeSpace(WidgetRef ref, String id, {String? before}) {
  ref
      .read(spaceOrderProvider.notifier)
      .placeBefore(
        id,
        before,
        shown: [
          for (final block in ref.read(dockBlocksProvider).items) block[0].id,
        ],
      );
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
