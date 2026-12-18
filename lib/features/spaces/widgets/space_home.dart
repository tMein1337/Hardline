// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Membership;

import '../../../core/matrix/room_capabilities.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../rooms/room_admin.dart';
import '../../shell/selection_providers.dart';
import '../space_hierarchy_provider.dart';
import '../space_list_provider.dart';
import 'invite_people_dialog.dart';
import '../../../l10n/l10n.dart';

/// What a space contains, and a way into it.
///
/// Shown when a space is selected and no room in it is. Before this the same
/// position drew "No room selected", and a space whose rooms you had not
/// joined drew "This space has no rooms you have joined" — a dead end with
/// nothing to click, in a client that had no way to join a room at all.
class SpaceHome extends ConsumerWidget {
  const SpaceHome({super.key, required this.spaceId});

  static const _maxContentWidth = 720.0;

  final String spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final children = ref.watch(spaceHierarchyProvider(spaceId));
    final name = ref
        .watch(spaceListProvider)
        .items
        .where((space) => space.id == spaceId)
        .map((space) => space.name)
        .firstOrNull;

    return Container(
      color: context.shapes.floating
          ? Colors.transparent
          : context.colors.timelineBackground,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxContentWidth),
          child: children.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => _Message(
              text: l10n.couldNotReadWhat(error),
              // The provider keeps its result, failures included, so without
              // a way to ask again one dropped request lasts until restart.
              onRetry: () => ref.invalidate(spaceHierarchyProvider(spaceId)),
            ),
            data: (contents) => contents.children.isEmpty
                ? _Message(text: l10n.spaceEmptyContentsNot)
                : _List(
                    spaceId: spaceId,
                    spaceName: name,
                    rooms: contents.children,
                    truncated: contents.truncated,
                  ),
          ),
        ),
      ),
    );
  }
}

/// "3 rooms and 2 spaces", or "The first …" when the server had more.
///
/// Counted apart, because a space listed inside another is a place with
/// contents of its own and calling it a room undersells what is behind it.
String spaceContentsSummary(List<SpaceChild> rooms, {required bool truncated}) {
  final spaces = rooms.where((room) => room.isSpace).length;
  final plain = rooms.length - spaces;
  final parts = [
    if (plain > 0) '$plain ${plain == 1 ? "room" : "rooms"}',
    if (spaces > 0) '$spaces ${spaces == 1 ? "space" : "spaces"}',
  ];
  // Not "all of it" when it is not: a list that stops without a word reads
  // as the whole list.
  return '${truncated ? "The first " : ""}${parts.join(" and ")}';
}

/// What a space contains, as the body of the Rooms card on its overview in
/// the floating layouts: each room with Join or a way in.
class SpaceRoomsList extends ConsumerWidget {
  const SpaceRoomsList({super.key, required this.spaceId});

  final String spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final space = ref.watch(clientProvider).getRoomById(spaceId);
    final removable = space != null && canRemoveFromSpace(space);
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
      child: Text(text, style: context.text.subtitle),
    );

    return ref
        .watch(spaceHierarchyProvider(spaceId))
        .when(
          loading: () => const Padding(
            padding: EdgeInsets.all(12),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
          error: (error, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              note(l10n.couldNotReadWhatSpace),
              // See SpaceHome: the failure is cached until asked again.
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: _RetryButton(
                  onTap: () => ref.invalidate(spaceHierarchyProvider(spaceId)),
                ),
              ),
            ],
          ),
          data: (contents) => contents.children.isEmpty
              ? note(l10n.nothingSpaceCanSee)
              : Column(
                  key: const Key('space_contents'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final room in contents.children)
                      _Row(
                        key: ValueKey(room.roomId),
                        spaceId: spaceId,
                        room: room,
                        removable: removable,
                      ),
                    if (contents.truncated)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
                        child: Text(
                          l10n.onlyFirstMaxHierarchyRoomsListed(
                            kMaxHierarchyRooms,
                          ),
                          style: context.text.timestamp,
                        ),
                      ),
                  ],
                ),
        );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(40),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, style: context.text.subtitle, textAlign: TextAlign.center),
        if (onRetry case final retry?) ...[
          const SizedBox(height: 12),
          _RetryButton(onTap: retry),
        ],
      ],
    ),
  );
}

class _List extends ConsumerWidget {
  const _List({
    required this.spaceId,
    required this.spaceName,
    required this.rooms,
    required this.truncated,
  });

  final String spaceId;
  final String? spaceName;
  final List<SpaceChild> rooms;

  /// Whether the server had more than was fetched.
  final bool truncated;

  String get _summary =>
      l10n.truncatedHere(spaceContentsSummary(rooms, truncated: truncated));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final space = ref.watch(clientProvider).getRoomById(spaceId);
    final removable = space != null && canRemoveFromSpace(space);

    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 40, 32, 60),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(spaceName ?? l10n.space, style: context.text.title),
                  const SizedBox(height: 4),
                  Text(_summary, style: context.text.subtitle),
                ],
              ),
            ),
            // Only when the server would accept it. An invite button that
            // fails on the click is worse than no invite button, because the
            // failure looks like the app being broken rather than like a
            // permission somebody does not have.
            if (space != null && canInvite(space))
              OutlinedButton.icon(
                onPressed: () => InvitePeopleDialog.show(
                  context,
                  roomId: spaceId,
                  roomName: spaceName ?? l10n.space2,
                  isSpace: true,
                ),
                icon: const Icon(Icons.person_add_alt, size: 18),
                label: Text(l10n.invite),
              ),
          ],
        ),
        const SizedBox(height: 24),
        for (final room in rooms) ...[
          _Row(
            key: ValueKey(room.roomId),
            spaceId: spaceId,
            room: room,
            removable: removable,
          ),
          const SizedBox(height: 8),
        ],
        if (truncated)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.spaceHasMoreThan(kMaxHierarchyRooms),
              style: context.text.timestamp,
            ),
          ),
      ],
    );
  }
}

class _Row extends ConsumerStatefulWidget {
  const _Row({
    super.key,
    required this.spaceId,
    required this.room,
    required this.removable,
  });

  final String spaceId;
  final SpaceChild room;

  /// Whether this account may take rooms out of this space.
  final bool removable;

  @override
  ConsumerState<_Row> createState() => _RowState();
}

class _RowState extends ConsumerState<_Row> {
  bool _joining = false;
  String? _error;

  /// Whether this account is in the room now, from sync rather than from
  /// [SpaceChild.joined].
  ///
  /// The hierarchy is fetched once and kept, so its flag goes stale the
  /// moment the room is joined or left anywhere but this row — from another
  /// client, the room list, an invite. Watched once, at the top of build.
  bool _watchJoined() {
    final client = ref.watch(clientProvider);
    final roomId = widget.room.roomId;
    return ref.watch(
      matrixTickProvider.select(
        (_) => client.getRoomById(roomId)?.membership == Membership.join,
      ),
    );
  }

  /// Takes the room out of the space, and nothing else.
  ///
  /// Asked first, in words that say what it is not. "Remove" beside a room
  /// reads as "delete the room" to anybody who has not thought about what a
  /// space is, and the two could not be further apart: this leaves the room,
  /// its members and its history exactly as they were.
  Future<void> _remove() async {
    final colors = context.colors;
    final noun = widget.room.isSpace ? 'space' : 'room';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: colors.floatingSurface,
        title: Text(
          l10n.takeNameOutSpace(widget.room.name),
          style: context.text.title,
        ),
        content: SizedBox(
          width: 400,
          child: Text(
            l10n.takeOutOfThisSpaceBody(noun),
            style: context.text.messageBody,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.takeOut, style: TextStyle(color: colors.danger)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      await ref
          .read(roomAdminProvider)
          .removeFromSpace(widget.spaceId, widget.room.roomId);
      // The overview is a fetch, not a view of local state, so it has to be
      // told. The room list finds out from sync on its own.
      ref.invalidate(spaceHierarchyProvider(widget.spaceId));
      if (mounted) setState(() => _joining = false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _joining = false;
          _error = error.toString().contains('M_FORBIDDEN')
              ? l10n.homeserverRefusedMayNotHave
              : error.toString();
        });
      }
    }
  }

  Future<void> _join() async {
    if (_joining) return;
    setState(() {
      _joining = true;
      _error = null;
    });

    try {
      final client = ref.read(clientProvider);
      // By id rather than by alias, and with the space itself as a via: a room
      // this account has never touched may live on a server we have never
      // spoken to, and the space is the only thing that knows where it is.
      await client.joinRoom(widget.room.roomId, via: _viaServers());

      if (!mounted) return;
      // The hierarchy carries a joined flag that is now stale, and the room
      // list is driven by sync rather than by this — so only the former needs
      // telling.
      ref.invalidate(spaceHierarchyProvider(widget.spaceId));
      if (widget.room.isSpace) {
        _openSpace();
      } else {
        _open();
      }
    } catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  /// Servers worth trying, newest knowledge first.
  ///
  /// The space's own server always knows about its children, and for a room
  /// nobody here has joined it is frequently the only one that does.
  List<String> _viaServers() {
    final colon = widget.spaceId.indexOf(':');
    if (colon < 0) return const [];
    return [widget.spaceId.substring(colon + 1)];
  }

  void _open() {
    ref
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: widget.spaceId, roomId: widget.room.roomId);
  }

  /// A space opens *as* a space — it becomes the rail selection rather than
  /// the open room inside its parent.
  void _openSpace() =>
      ref.read(selectedSpaceIdProvider.notifier).select(widget.room.roomId);

  String _describe(Object error) {
    final text = error.toString();
    if (text.contains('M_FORBIDDEN')) {
      return l10n.roomInviteOnlySomebody;
    }
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final joined = _watchJoined();
    if (context.shapes.floating) return _floating(context, joined);
    final colors = context.colors;
    final room = widget.room;

    return Hoverable(
      cursor: joined ? SystemMouseCursors.click : MouseCursor.defer,
      onTap: joined ? _open : null,
      builder: (context, hovered) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: hovered && joined
              ? colors.listItemHover
              : colors.elevatedSurface,
          borderRadius: BorderRadius.circular(context.metrics.rowRadius * 3),
          border: Border.all(color: colors.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                MxAvatar(
                  name: room.name,
                  seed: room.roomId,
                  mxcUri: room.avatarMxc,
                  size: 34,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              room.name,
                              style: context.text.username,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (room.isEncrypted) ...[
                            const SizedBox(width: 6),
                            Icon(Icons.lock, size: 12, color: colors.textFaint),
                          ],
                          if (room.isSpace) ...[
                            const SizedBox(width: 6),
                            Text(l10n.spaceTag, style: context.text.timestamp),
                          ],
                        ],
                      ),
                      Text(
                        '${room.memberCount} '
                        '${room.memberCount == 1 ? "member" : "members"}',
                        style: context.text.timestamp,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _action(context, joined),
                // Only when the server would accept it, like the invite
                // button above. It is a change to the space, so being able
                // to do anything in the room listed is beside the point.
                if (widget.removable && !_joining)
                  IconButton(
                    key: Key('space_remove_${room.roomId}'),
                    tooltip: l10n.takeOutSpace,
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.link_off, color: colors.textFaint),
                    onPressed: _remove,
                  ),
              ],
            ),
            if (room.topic case final topic? when topic.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                topic,
                style: context.text.subtitle,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (_error case final message?) ...[
              const SizedBox(height: 8),
              Text(
                message,
                style: context.text.timestamp.copyWith(color: colors.danger),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// A row on the overview's Rooms card: like the other rows there.
  Widget _floating(BuildContext context, bool joined) {
    final colors = context.colors;
    final room = widget.room;
    final open = room.isSpace ? _openSpace : _open;
    final members =
        '${room.memberCount} ${room.memberCount == 1 ? "member" : "members"}';

    return Hoverable(
      key: Key('space_room_${room.roomId}'),
      cursor: joined ? SystemMouseCursors.click : MouseCursor.defer,
      onTap: joined ? open : null,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        margin: const EdgeInsets.symmetric(horizontal: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: ShapeDecoration(
          color: hovered && joined ? colors.listItemHover : null,
          shape: context.shapes.row(),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MxAvatar(
              name: room.name,
              seed: room.roomId,
              mxcUri: room.avatarMxc,
              size: 32,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          room.name,
                          style: context.text.username.copyWith(
                            fontSize: context.text.sized(13),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (room.isEncrypted) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.lock, size: 12, color: colors.textFaint),
                      ],
                    ],
                  ),
                  Text(
                    [
                      if (room.isSpace) l10n.space,
                      members,
                      if (room.topic case final topic? when topic.isNotEmpty)
                        topic,
                    ].join(' · '),
                    style: context.text.timestamp,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (_error case final message?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        message,
                        style: context.text.timestamp.copyWith(
                          color: colors.danger,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (_joining)
              const Padding(
                padding: EdgeInsets.all(4),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else ...[
              if (!joined)
                _Pill(
                  key: Key('space_join_${room.roomId}'),
                  label: room.isSpace ? l10n.joinSpace : l10n.join,
                  onTap: _join,
                )
              else if (hovered)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: colors.textMuted,
                  ),
                ),
              if (widget.removable && hovered)
                Hoverable(
                  key: Key('space_remove_${room.roomId}'),
                  onTap: _remove,
                  builder: (context, over) => AppTooltip(
                    message: l10n.takeOutSpace,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(6, 3, 0, 3),
                      child: Icon(
                        Icons.link_off,
                        size: 16,
                        color: over ? colors.textHeader : colors.textFaint,
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _action(BuildContext context, bool joined) {
    if (_joining) {
      return const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }

    if (joined) {
      return widget.room.isSpace
          ? TextButton(onPressed: _openSpace, child: Text(l10n.open))
          : TextButton(onPressed: _open, child: Text(l10n.open));
    }

    // A nested space can be joined now that the rail has somewhere to put it
    // and something to do with it. It used to say "Not joined" and offer
    // nothing, on the grounds that a second rail entry would be a surprise —
    // but that was really the absence of any way to join a space at all, and
    // arriving on the rail is exactly what joining one means.
    return FilledButton(
      onPressed: _join,
      child: Text(widget.room.isSpace ? l10n.joinSpace : l10n.join),
    );
  }
}

/// "Try again" under a failed read: a compact, neutral button, since it is
/// never the main action of the page.
class _RetryButton extends StatelessWidget {
  const _RetryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: hovered ? 0.1 : 0.06),
          borderRadius: BorderRadius.circular(8),
        ),
        // As wide as its label, also in a column that would stretch it.
        child: Center(
          widthFactor: 1,
          child: Text(
            l10n.tryAgain,
            style: context.text.timestamp.copyWith(
              color: colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Join on the overview's Rooms card.
class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: colors.textLink.withValues(alpha: hovered ? 0.3 : 0.18),
          shape: context.shapes.row(),
        ),
        child: Text(
          label,
          style: context.text.timestamp.copyWith(
            color: colors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
