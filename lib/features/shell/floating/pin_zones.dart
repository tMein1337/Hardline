// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../activity/widgets/user_context_menu.dart';
import '../../chat/backgrounds/background_picker.dart';
import '../../rooms/widgets/avatar_call_mark.dart';
import '../../rooms/widgets/avatar_unread_mark.dart';
import '../../rooms/widgets/room_menu.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../rooms/widgets/room_avatar.dart';
import '../../rooms/room_list_item.dart';
import '../../spaces/space_summary.dart';
import '../../voice/join_voice_action.dart';
import '../selection_providers.dart';
import '../split_view.dart';
import 'dm_drag.dart';
import 'dock_chat_picture.dart';
import 'dock_button.dart';
import 'dock_entries_provider.dart';
import 'floating_card.dart';
import 'pinned_dms.dart';
import '../../common/emoji_text.dart';

/// Height of one tile in the top zone.
const _kTileHeight = 72.0;

/// The face on such a tile.
const _kTileAvatar = 44.0;

/// Tiles per row in the top zone.
const _kTilesPerRow = 4;

/// Rows the top zone shows before it scrolls; half a row more hints at it.
const _kTopZoneMaxHeight = _kTileHeight * 2.5;

/// The right-click menu of a chat in the dock or a pin zone: the person, with
/// pinning, or the room's menu for a room, a group chat and when the other
/// person is unknown (they left).
void openDockChatMenu(BuildContext context, RoomListItem room) {
  final userId = room.directUserId;
  if (userId == null) {
    openRoomMenu(context, room.id);
    return;
  }
  UserContextMenu.show(
    context,
    userId: userId,
    displayName: room.name,
    avatarMxc: room.avatarMxc,
    roomId: room.id,
  );
}

/// What a drop target needs to know about the drag over it.
///
/// [hidden] is the pinned entry the drag would duplicate: the same person
/// dragged here from elsewhere. [lifted] is the one being dragged out of
/// this zone, which is still built (a [Draggable] has to stay mounted) but
/// takes no room.
({String? hidden, String? lifted, bool over}) _dragHere(
  DmDragState? drag,
  PinZone zone,
) {
  if (drag == null) return (hidden: null, lifted: null, over: false);
  final over = drag.over == zone;
  final id = drag.data.roomId;
  return (
    hidden: over && drag.data.from != zone ? id : null,
    lifted: drag.data.from == zone ? id : null,
    over: over,
  );
}

/// Base for both zones: one [DragTarget] that works out where a drop would
/// go from the pointer, and keeps a gap open there.
abstract class _PinZoneState<T extends ConsumerStatefulWidget>
    extends ConsumerState<T> {
  PinZone get zone;

  /// Where the items are laid out, to turn the pointer into an index.
  final itemsKey = GlobalKey();

  /// The gap's place among the entries that stay, while a drag is over.
  int? slot;

  /// Index among the entries that stay for a pointer at [local],
  /// while [data] is dragged.
  int indexAt(Offset local, DmDragData data);

  /// What is pinned here but [data]. Not kept from the last build: a quick
  /// drag can be over before the next.
  List<String> _staying(DmDragData data) => [
    for (final id in pinned)
      if (id != data.roomId) id,
  ];

  /// Whether [data] can be pinned here.
  bool accepts(DmDragData data) => true;

  /// What is pinned here, in the order shown.
  Iterable<String> get pinned;

  /// Where among the others the one lifted out of here was.
  int? ownPlace(DmDragData? data) {
    if (data?.from != zone) return null;
    final at = pinned.toList().indexOf(data!.roomId);
    return at < 0 ? null : at;
  }

  /// Picking up something below the zone opens it right under the pointer, or
  /// a space folds its subspaces away and moves the dock. That alone must not
  /// pin or move it.
  bool _meant(DmDragData data) {
    if (data.space == null && !data.inList) return true;
    final pointer = ref.read(dmDragProvider.notifier).pointer;
    // The zone shows that it would take one from below, so any way counts.
    return pointer.awayInList || data.from == null && pointer.away;
  }

  void _move(DragTargetDetails<DmDragData> details) {
    // A target hears of drags it does not take as well.
    if (!accepts(details.data)) return;
    final own = ownPlace(details.data);
    if (!_meant(details.data)) {
      if (own == null) return;
      ref.read(dmDragProvider.notifier).hover(zone);
      if (slot != own) setState(() => slot = own);
      return;
    }
    ref.read(dmDragProvider.notifier).hover(zone);
    final box = itemsKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final next = indexAt(
      box.globalToLocal(details.offset),
      details.data,
    ).clamp(0, _staying(details.data).length);
    if (next != slot) setState(() => slot = next);
  }

  void _leave() {
    ref.read(dmDragProvider.notifier).leave(zone);
    if (slot != null) setState(() => slot = null);
  }

  /// Puts what is dragged before the entry at the gap.
  void _accept(DmDragData data) {
    final staying = _staying(data);
    final index = slot;
    if (index == null) return;
    setState(() => slot = null);
    if (!_meant(data) || index == ownPlace(data)) return;
    ref
        .read(pinsOf(zone).notifier)
        .placeBefore(
          data.roomId,
          index < staying.length ? staying[index] : null,
        );
  }

  Widget target({
    required Widget Function(BuildContext context, bool over) builder,
  }) {
    return DragTarget<DmDragData>(
      onWillAcceptWithDetails: (details) => accepts(details.data),
      onMove: (details) => _move(details),
      onLeave: (_) => _leave(),
      onAcceptWithDetails: (details) => _accept(details.data),
      builder: (context, candidates, _) =>
          builder(context, candidates.isNotEmpty && slot != null),
    );
  }
}

/// Pin zone in the spaces dock: below Home, above the spaces. Takes chats and
/// spaces, in any order.
///
/// Takes no room while nothing is pinned and nothing is dragged.
class DockPinZone extends ConsumerStatefulWidget {
  const DockPinZone({super.key});

  @override
  ConsumerState<DockPinZone> createState() => _DockPinZoneState();
}

class _DockPinZoneState extends _PinZoneState<DockPinZone> {
  @override
  PinZone get zone => PinZone.dock;

  @override
  Iterable<String> get pinned =>
      ref.read(dockPinsProvider).items.map((pin) => pin.id);

  @override
  int indexAt(Offset local, DmDragData data) {
    final pins = ref.read(dockPinsProvider).items;
    final own = ownPlace(data);
    return dockSlotAt(
      local.dy,
      [
        for (final pin in pins)
          if (pin.id != data.roomId) dockItemHeight(pin),
      ],
      gap: slot ?? own,
      gapHeight: own == null || _lifted == data.roomId
          ? kDockGapHeight
          : dockItemHeight(pins[own]),
    );
  }

  /// The entry drawn as lifted. Until it is, all of it is still there.
  String? _lifted;

  @override
  Widget build(BuildContext context) {
    final drag = ref.watch(dmDragProvider);
    _lifted = drag?.data.roomId;
    final pins = ref.watch(dockPinsProvider).items;
    if (drag == null && pins.isEmpty) return const SizedBox.shrink();

    final here = _dragHere(drag, zone);
    final shown = [
      for (final pin in pins)
        if (pin.id != here.hidden) pin,
    ];
    final openRoomId = ref.watch(selectedRoomIdProvider);
    final colors = context.colors;
    final shapes = context.shapes;
    final radius = (shapes.cardRadius * 0.7).clamp(6.0, 21.0) + 3;

    return Semantics(
      container: true,
      label: l10n.pinnedToDockZone,
      child: target(
        builder: (context, over) {
          final gapAt = over ? slot : null;
          final children = <Widget>[];
          var visible = 0;
          final ofSpace = drag?.data.isPeople == false;
          for (final pin in shown) {
            if (pin.id != here.lifted) {
              if (gapAt == visible) {
                children.add(DockSlot(hot: true, space: ofSpace, pin: true));
              }
              visible++;
            }
            if (pin.block case final block?) {
              children.add(
                DockBlockEntry(
                  key: ValueKey(pin.id),
                  block: block,
                  lifted: pin.id == here.lifted,
                  from: zone,
                ),
              );
              continue;
            }
            children.add(
              DockChatEntry(
                key: ValueKey(pin.id),
                chat: pin.chat!,
                from: zone,
                selected: openRoomId == pin.id,
              ),
            );
          }
          if (gapAt != null && gapAt >= visible) {
            children.add(DockSlot(hot: true, space: ofSpace, pin: true));
          } else if (drag != null && visible == 0 && gapAt == null) {
            children.add(DockSlot(hot: false, space: ofSpace, pin: true));
          }

          final dragging = drag != null;
          final zoneShape = shapes.rounded(radius.toDouble());
          final body = AnimatedContainer(
            key: const Key('dock_pin_zone'),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: 54,
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.symmetric(vertical: 2),
            decoration: ShapeDecoration(
              color: over
                  ? colors.listItemHover
                  : colors.listItemHover.withValues(
                      alpha: colors.listItemHover.a * 0.5,
                    ),
              shape: zoneShape.copyWith(
                side: over
                    ? BorderSide(color: colors.textHeader, width: 1.5)
                    : BorderSide.none,
              ),
            ),
            child: Column(
              key: itemsKey,
              mainAxisSize: MainAxisSize.min,
              children: children,
            ),
          );
          // Same tree while dragging or not, so the lifted entry's
          // Draggable stays mounted.
          return Center(
            child: DashedOutline(
              shape: zoneShape,
              color: dragging && !over ? colors.textMuted : Colors.transparent,
              child: body,
            ),
          );
        },
      ),
    );
  }
}

/// Where a drop in the dock would land.
class DockSlot extends StatelessWidget {
  const DockSlot({
    super.key,
    required this.hot,
    required this.space,
    this.pin = false,
  });

  final bool hot;

  /// Has the shape of a space or a room rather than a person's.
  final bool space;

  /// Whether letting go here pins.
  final bool pin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const size = 42.0;
    final shapes = context.shapes;
    final shape = space
        ? shapes.rounded(
            (shapes.cardRadius * 0.7).clamp(6.0, size / 2).toDouble(),
          )
        : shapes.avatar(size);
    return SizedBox(
      key: Key(pin ? 'dock_pin_slot' : 'dock_space_slot'),
      height: kDockGapHeight,
      child: Center(
        child: DashedOutline(
          shape: shape,
          color: hot ? colors.textHeader : colors.textMuted,
          child: Container(
            width: size,
            height: size,
            decoration: ShapeDecoration(
              color: hot ? colors.listItemHover : null,
              shape: shape,
            ),
            child: pin
                ? Icon(
                    Icons.push_pin_outlined,
                    size: 16,
                    color: hot ? colors.textHeader : colors.textMuted,
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// A chat in the dock, to be dragged: out of the pin zone [from], or from
/// among the spaces without one.
class DockChatEntry extends StatelessWidget {
  const DockChatEntry({
    super.key,
    required this.chat,
    required this.selected,
    this.from,
  });

  final RoomListItem chat;
  final bool selected;
  final PinZone? from;

  @override
  Widget build(BuildContext context) => DmDraggable(
    key: Key('dock_dm_drag_${chat.id}'),
    data: DmDragData.of(chat, from: from, inList: from == null),
    child: DockChatButton(
      key: Key('dock_dm_${chat.id}'),
      room: chat,
      selected: selected,
    ),
  );
}

/// A chat in the dock: opens it, under the entry that lists it.
class DockChatButton extends ConsumerWidget {
  const DockChatButton({super.key, required this.room, required this.selected});

  final RoomListItem room;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    const size = 42.0;
    final shapes = context.shapes;
    final radius = (shapes.cardRadius * 0.7).clamp(6.0, size / 2).toDouble();
    final OutlinedBorder ring = room.isDirect
        ? shapes.avatar(size + 4)
        : shapes.rounded(radius);
    // A room is as large as a space beside it, and gives way to its ring.
    final inset = room.isDirect || selected ? 2.0 : 0.0;
    return AppTooltip(
      side: TooltipSide.right,
      message: room.name,
      // Holding it picks it up, and that names it.
      triggerMode: TooltipTriggerMode.manual,
      child: Hoverable(
        onTap: () {
          if (openAside(ref, room.id)) return;
          ref
              .read(splitViewProvider.notifier)
              .open(
                spaceId: placeOfRoom(ref.read(clientProvider), room.id),
                roomId: room.id,
              );
        },
        onSecondaryTap: () => openDockChatMenu(context, room),
        held: ref.watch(
          backgroundCardRoomProvider.select((id) => id == room.id),
        ),
        builder: (context, hovered) => SizedBox(
          height: kDockGapHeight,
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
                            shape: ring.copyWith(
                              side: BorderSide(
                                color: colors.textHeader,
                                width: 2,
                              ),
                            ),
                          )
                        : null,
                    padding: EdgeInsets.all(inset),
                    child: DockChatPicture(
                      id: room.id,
                      name: room.name,
                      avatarMxc: room.avatarMxc,
                      isPeople: room.isDirect,
                      faces: room.faces,
                      size: size - 2 * inset,
                      radius: radius - inset,
                    ),
                  ),
                  AvatarUnreadMark(
                    room: room,
                    badge: const Offset(-7, -5),
                    dot: const Offset(-1, -2),
                    surface: colors.cardSurface,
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

/// Pin zone at the top of Home's room card: "Pinned", above all other direct
/// chats, as a grid of faces.
///
/// Takes no room while nothing is pinned and nothing is dragged.
class TopPinZone extends ConsumerStatefulWidget {
  const TopPinZone({super.key});

  @override
  ConsumerState<TopPinZone> createState() => _TopPinZoneState();
}

class _TopPinZoneState extends _PinZoneState<TopPinZone> {
  @override
  PinZone get zone => PinZone.top;

  @override
  Iterable<String> get pinned =>
      ref.read(pinnedZoneDmsProvider(zone)).items.map((dm) => dm.id);

  double _tileWidth = 64;

  @override
  bool accepts(DmDragData data) => data.isPeople;

  @override
  int indexAt(Offset local, DmDragData data) {
    final col = (local.dx / _tileWidth).floor().clamp(0, _kTilesPerRow - 1);
    final row = (local.dy / _kTileHeight).floor().clamp(0, 1 << 20);
    return row * _kTilesPerRow + col;
  }

  @override
  Widget build(BuildContext context) {
    // Not for a room or a space: those cannot be pinned here.
    final drag = switch (ref.watch(dmDragProvider)) {
      final drag? when accepts(drag.data) => drag,
      _ => null,
    };
    final dms = ref.watch(pinnedZoneDmsProvider(zone)).items;
    if (drag == null && dms.isEmpty) return const SizedBox.shrink();

    final here = _dragHere(drag, zone);
    final shown = [
      for (final dm in dms)
        if (dm.id != here.hidden) dm,
    ];
    final staying = [
      for (final dm in shown)
        if (dm.id != here.lifted) dm.id,
    ];
    final visibleRooms = ref.watch(visibleRoomIdsProvider);
    final colors = context.colors;
    final shapes = context.shapes;

    return Semantics(
      container: true,
      label: l10n.pinnedToTopZone,
      child: target(
        builder: (context, over) {
          final dragging = drag != null;
          final gapAt = over ? slot : null;
          final zoneShape = shapes.row();

          // One shape for every state: the lifted tile's Draggable has to
          // stay mounted until the drag ends, or it never hears the drop.
          final content = LayoutBuilder(
            builder: (context, constraints) {
              _tileWidth = constraints.maxWidth / _kTilesPerRow;
              final tiles = <Widget>[
                if (staying.isEmpty && dragging)
                  SizedBox(
                    width: constraints.maxWidth,
                    child: _EmptyTopSlot(hot: gapAt != null),
                  ),
              ];
              var visible = 0;
              for (final dm in shown) {
                if (dm.id != here.lifted) {
                  if (gapAt == visible) tiles.add(_tileSlot());
                  visible++;
                }
                tiles.add(
                  DmDraggable(
                    key: Key('top_dm_drag_${dm.id}'),
                    data: DmDragData.of(dm, from: zone),
                    child: SizedBox(
                      width: _tileWidth,
                      child: _PinnedTile(
                        key: Key('top_dm_${dm.id}'),
                        room: dm,
                        selected: visibleRooms.contains(dm.id),
                      ),
                    ),
                  ),
                );
              }
              if (staying.isNotEmpty && gapAt != null && gapAt >= visible) {
                tiles.add(_tileSlot());
              }
              return Wrap(key: itemsKey, children: tiles);
            },
          );

          final body = AnimatedContainer(
            key: const Key('top_pin_zone'),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            margin: const EdgeInsets.fromLTRB(6, 2, 6, 2),
            padding: const EdgeInsets.only(bottom: 6),
            decoration: ShapeDecoration(
              color: over ? colors.listItemHover : null,
              shape: zoneShape.copyWith(
                side: over
                    ? BorderSide(color: colors.textHeader, width: 1.5)
                    : BorderSide.none,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardSectionTitle(l10n.pinnedSection),
                // Many pins scroll here instead of pushing the list out of
                // the card.
                // A short window gives it less, so the card never overflows.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (MediaQuery.sizeOf(context).height * 0.2).clamp(
                      _kTileHeight,
                      _kTopZoneMaxHeight,
                    ),
                  ),
                  child: SingleChildScrollView(child: content),
                ),
              ],
            ),
          );
          return DashedOutline(
            shape: zoneShape,
            color: dragging && !over ? colors.textMuted : Colors.transparent,
            child: body,
          );
        },
      ),
    );
  }

  Widget _tileSlot() {
    final colors = context.colors;
    return SizedBox(
      key: const Key('top_pin_slot'),
      width: _tileWidth,
      height: _kTileHeight,
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: DashedOutline(
            shape: context.shapes.avatar(44),
            color: colors.textHeader,
            child: Container(
              width: 44,
              height: 44,
              decoration: ShapeDecoration(
                color: colors.listItemHover,
                shape: context.shapes.avatar(44),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The top zone with nothing in it, while a drag runs.
class _EmptyTopSlot extends StatelessWidget {
  const _EmptyTopSlot({required this.hot});

  final bool hot;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fg = hot ? colors.textHeader : colors.textMuted;
    return Padding(
      key: const Key('top_pin_empty'),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: DashedOutline(
        shape: context.shapes.row(),
        color: fg,
        child: Container(
          height: 64,
          decoration: ShapeDecoration(
            color: hot ? colors.listItemHover : null,
            shape: context.shapes.row(),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.push_pin_outlined, size: 15, color: fg),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  l10n.dropHereToPinTop,
                  style: context.text.subtitle.copyWith(
                    fontSize: context.text.sized(12.5),
                    color: fg,
                  ),
                  maxLines: 2,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One face in the top zone: avatar, name, what is unread, a running call.
class _PinnedTile extends ConsumerWidget {
  const _PinnedTile({super.key, required this.room, required this.selected});

  final RoomListItem room;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final unread = room.hasUnread;
    return AppTooltip(
      message: room.name,
      triggerMode: TooltipTriggerMode.manual,
      child: Hoverable(
        onTap: () =>
            pickRoomFromList(ref, spaceId: kHomeSpaceId, roomId: room.id),
        onDoubleTap: joinOnDoubleClick(context, ref, room),
        onSecondaryTap: () => openDockChatMenu(context, room),
        held: ref.watch(
          backgroundCardRoomProvider.select((id) => id == room.id),
        ),
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: _kTileHeight,
          padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
          decoration: ShapeDecoration(
            color: selected
                ? colors.cardSelected
                : (hovered ? colors.listItemHover : null),
            shape: context.shapes.row(),
          ),
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              Column(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      RoomAvatar(
                        name: room.name,
                        seed: room.id,
                        mxcUri: room.avatarMxc,
                        faces: room.faces,
                        size: _kTileAvatar,
                      ),
                      AvatarUnreadMark(
                        room: room,
                        badge: const Offset(-8, -4),
                        dot: const Offset(-2, -1),
                        surface: colors.cardSurface,
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  EmojiText(
                    room.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: context.text.username.copyWith(
                      fontSize: context.text.sized(11.5),
                      fontWeight: unread || selected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: selected || hovered || unread
                          ? colors.textHeader
                          : colors.textPrimary,
                    ),
                  ),
                ],
              ),
              // Over the whole tile rather than in the avatar's stack: what
              // hangs over the edge of that one takes no clicks.
              Positioned(
                top: _kTileAvatar + 5 - AvatarCallMark.size,
                left: 0,
                right: 0,
                child: LayoutBuilder(
                  builder: (context, box) => Padding(
                    // 6 px past the avatar, or at the tile's edge where a
                    // slim room card leaves less than that.
                    padding: EdgeInsets.only(
                      left: math.min(
                        (box.maxWidth + _kTileAvatar) / 2 +
                            6 -
                            AvatarCallMark.size,
                        box.maxWidth - AvatarCallMark.size,
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.topLeft,
                      heightFactor: 1,
                      child: AvatarCallMark(
                        room: room,
                        surface: colors.cardSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
