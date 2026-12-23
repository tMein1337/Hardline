// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/space_children.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../../notifications/push_routes.dart';
import '../space_hierarchy_provider.dart';
import '../../../l10n/l10n.dart';

/// Files rooms this account is already in under [spaceId]: an
/// `m.space.child` in the space for each, and an `m.space.parent` in the
/// room where this account may write one, so the room knows its space too.
Future<void> showAddExistingRooms(BuildContext context, String spaceId) =>
    showDialog<void>(
      context: context,
      builder: (_) => _AddExistingRooms(spaceId: spaceId),
    );

class _AddExistingRooms extends ConsumerStatefulWidget {
  const _AddExistingRooms({required this.spaceId});

  final String spaceId;

  @override
  ConsumerState<_AddExistingRooms> createState() => _AddExistingRoomsState();
}

class _AddExistingRoomsState extends ConsumerState<_AddExistingRooms> {
  final _picked = <String>{};
  String _filter = '';
  bool _busy = false;
  String? _error;

  Future<void> _add() async {
    // Taken now: Cancel stays enabled while this runs, and the overview has to
    // be told even if the dialog is gone by the time the requests finish.
    final providers = ProviderScope.containerOf(context, listen: false);
    final client = ref.read(clientProvider);
    final space = client.getRoomById(widget.spaceId);
    if (space == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final failed = <String>[];
    for (final roomId in _picked) {
      try {
        await space.setSpaceChild(roomId);
        final room = client.getRoomById(roomId);
        if (room != null && room.canChangeStateEvent(EventTypes.SpaceParent)) {
          await client.setRoomStateWithKey(
            roomId,
            EventTypes.SpaceParent,
            space.id,
            {
              'via': [?client.userID?.domain],
            },
          );
        }
      } catch (error) {
        failed.add(
          '${displaySafeName(client.getRoomById(roomId)?.getLocalizedDisplayname() ?? roomId)}: $error',
        );
      }
    }
    // The overview is a fetch, not a view of local state: without this the
    // rooms just added stay missing from it until the app restarts.
    if (failed.length < _picked.length) {
      providers.invalidate(spaceHierarchyProvider(widget.spaceId));
    }
    if (!mounted) return;
    if (failed.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _error = l10n.notAddedFailed(failed.join('\n'));
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final client = ref.watch(clientProvider);
    final space = client.getRoomById(widget.spaceId);
    final already = space == null ? const <String>{} : childRoomIdsOf(space);
    final rooms =
        [
          for (final room in client.rooms)
            if (room.membership == Membership.join &&
                room.id != widget.spaceId &&
                !already.contains(room.id))
              room,
        ]..sort(
          (a, b) => a.getLocalizedDisplayname().toLowerCase().compareTo(
            b.getLocalizedDisplayname().toLowerCase(),
          ),
        );
    final shown = [
      for (final room in rooms)
        if (room.getLocalizedDisplayname().toLowerCase().contains(
          _filter.toLowerCase(),
        ))
          room,
    ];

    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(
        l10n.addRoomsSpace(
          displaySafeName(space?.getLocalizedDisplayname() ?? l10n.space3),
        ),
        style: context.text.title,
      ),
      content: SizedBox(
        width: 440,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            UnsavedInput(
              unsaved: () => _picked.isNotEmpty,
              child: const SizedBox.shrink(),
            ),
            TextField(
              key: const Key('add_rooms_filter'),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: l10n.filter,
              ),
              onChanged: (value) => setState(() => _filter = value),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: Text(
                        l10n.noOtherRoomsAdd,
                        style: context.text.subtitle,
                      ),
                    )
                  : ListView(
                      children: [
                        for (final room in shown)
                          CheckboxListTile(
                            key: Key('add_rooms_${room.id}'),
                            dense: true,
                            value: _picked.contains(room.id),
                            onChanged: _busy
                                ? null
                                : (on) => setState(
                                    () => on == true
                                        ? _picked.add(room.id)
                                        : _picked.remove(room.id),
                                  ),
                            secondary: MxAvatar(
                              name: room.getLocalizedDisplayname(),
                              seed: room.id,
                              mxcUri: room.avatar?.toString(),
                              size: 28,
                            ),
                            title: Text(
                              displaySafeName(room.getLocalizedDisplayname()),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              room.isSpace
                                  ? l10n.space
                                  : room.isDirectChat
                                  ? l10n.directChat
                                  : room.canonicalAlias.isEmpty
                                  ? room.id
                                  : room.canonicalAlias,
                              style: context.text.timestamp,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
            ),
            if (_error != null)
              Text(_error!, style: TextStyle(color: colors.danger)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: const Key('add_rooms_confirm'),
          onPressed: _busy || _picked.isEmpty ? null : _add,
          child: Text(
            _picked.length <= 1
                ? l10n.add
                : l10n.addPickedCount(_picked.length),
          ),
        ),
      ],
    );
  }
}
