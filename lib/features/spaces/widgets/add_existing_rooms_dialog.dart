// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/group_chats.dart';
import '../../../core/matrix/space_children.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../notifications/push_routes.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../space_hierarchy_provider.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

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
          '${displaySafeName(client.getRoomById(roomId)?.shownName() ?? roomId)}: $error',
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
          (a, b) => a.shownName().toLowerCase().compareTo(
            b.shownName().toLowerCase(),
          ),
        );
    final names = <String, int>{};
    for (final room in rooms) {
      names.update(_nameOf(room), (count) => count + 1, ifAbsent: () => 1);
    }
    final shown = [
      for (final room in rooms)
        if (room.shownName().toLowerCase().contains(_filter.toLowerCase()))
          room,
    ];

    return SettingsDialog(
      width: 440,
      scrolls: false,
      title: l10n.addRoomsSpace(
        displaySafeName(space?.shownName() ?? l10n.space3),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('add_rooms_confirm'),
          onPressed: _busy || _picked.isEmpty ? null : _add,
          child: Text(l10n.addPickedCount(_picked.length)),
        ),
      ],
      children: [
        UnsavedInput(
          unsaved: () => _picked.isNotEmpty,
          child: TextField(
            key: const Key('add_rooms_filter'),
            style: context.text.inputText,
            decoration: settingsFieldDecoration(context, hint: l10n.findRoom),
            onChanged: (value) => setState(() => _filter = value),
          ),
        ),
        if (shown.isEmpty)
          SettingsDialogText(l10n.noOtherRoomsAdd)
        else
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: shown.length,
                itemBuilder: (context, index) => _row(
                  context,
                  shown[index],
                  sharesName: (names[_nameOf(shown[index])] ?? 0) > 1,
                ),
              ),
            ),
          ),
        if (_error case final message?)
          Text(
            message,
            style: settingsNoteStyle(context).copyWith(color: colors.danger),
          ),
      ],
    );
  }

  static String _nameOf(Room room) => displaySafeName(room.shownName());

  /// [sharesName] when another room on the list is called the same.
  Widget _row(BuildContext context, Room room, {required bool sharesName}) {
    final colors = context.colors;
    final name = _nameOf(room);
    final picked = _picked.contains(room.id);
    return Semantics(
      checked: picked,
      label: name,
      child: Hoverable(
        key: Key('add_rooms_${room.id}'),
        focusable: true,
        onTap: _busy
            ? null
            : () => setState(
                () => picked ? _picked.remove(room.id) : _picked.add(room.id),
              ),
        builder: (context, hovered) => Container(
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: ShapeDecoration(
            color: colors.textHeader.withValues(alpha: hovered ? 0.06 : 0),
            shape: context.shapes.rounded(12),
          ),
          child: Row(
            spacing: 12,
            children: [
              MxAvatar(
                name: name,
                seed: room.id,
                mxcUri: room.avatar?.toString(),
                size: 32,
                borderRadius: isPeopleChat(room)
                    ? null
                    : BorderRadius.circular(10),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    EmojiText(
                      name,
                      style: context.text.messageBody.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colors.textHeader,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      room.canonicalAlias.isNotEmpty &&
                              !room.isSpace &&
                              !isPeopleChat(room)
                          ? room.canonicalAlias
                          // Nothing else tells the two apart.
                          : sharesName
                          ? room.id
                          : room.isSpace
                          ? l10n.space
                          : room.isDirectChat
                          ? l10n.directChat
                          : isGroupChat(room)
                          ? l10n.groupChat
                          : l10n.chat,
                      style: settingsNoteStyle(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 20,
                height: 20,
                decoration: ShapeDecoration(
                  color: colors.switchOn.withValues(alpha: picked ? 1 : 0),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                    side: BorderSide(
                      color: picked ? colors.switchOn : colors.textMuted,
                      width: 2,
                    ),
                  ),
                ),
                child: picked
                    ? Icon(Icons.check, size: 14, color: onSwitchColor(context))
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
