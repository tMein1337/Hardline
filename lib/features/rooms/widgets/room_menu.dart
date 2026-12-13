// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/shapes.dart';
import '../../../theme/theme_context.dart';
import '../../chat/backgrounds/background_picker.dart';
import '../../common/context_card.dart';
import '../../notifications/notification_rules.dart';
import '../../settings/widgets/settings_layout.dart';
import '../../shell/selection_providers.dart';
import '../../spaces/space_summary.dart';
import '../room_admin.dart';
import 'room_manage_dialog.dart';

/// Right-click on a room or space.
///
/// The floating layouts open a card at the mouse with the everyday actions
/// and a way into the full settings; the legacy layout keeps opening the
/// settings dialog straight away, as it always did.
Future<void> openRoomMenu(BuildContext context, String roomId) {
  final floating = Theme.of(context).extension<AppShapes>()?.floating ?? false;
  if (!floating) return RoomManageDialog.show(context, roomId);
  return showContextCard(
    context,
    width: 232,
    builder: (_) => _RoomMenu(roomId: roomId, host: context),
  );
}

class _RoomMenu extends ConsumerWidget {
  const _RoomMenu({required this.roomId, required this.host});

  final String roomId;

  /// Where the card was opened from; the card itself is closed by the time
  /// an action runs.
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final room = ref.watch(clientProvider).getRoomById(roomId);
    if (room == null) return const SizedBox.shrink();
    final isSpace = room.isSpace;
    final noun = room.isDirectChat ? 'chat' : (isSpace ? 'space' : 'room');
    final unread = room.notificationCount > 0 || room.hasNewMessages;
    final address = room.canonicalAlias.isNotEmpty
        ? room.canonicalAlias
        : room.id;

    return ContextMenuCard(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: Text(
              displaySafeName(room.getLocalizedDisplayname()),
              style: context.text.timestamp,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          // A space holds no messages of its own to be notified about.
          if (!isSpace) ...[
            _NotifyChoice(roomId: roomId, host: host),
            const ContextDivider(),
          ],
        ],
      ),
      actions: [
        if (!isSpace && unread)
          CardAction(
            key: const Key('room_menu_read'),
            label: 'Mark as read',
            icon: Icons.done_all,
            onTap: () async {
              final last = room.lastEvent?.eventId;
              if (last != null) await room.setReadMarker(last, mRead: last);
            },
          ),
        CardAction(
          label: 'Copy link',
          icon: Icons.link,
          onTap: () async {
            final messenger = ScaffoldMessenger.maybeOf(host);
            await Clipboard.setData(
              ClipboardData(text: 'https://matrix.to/#/$address'),
            );
            messenger?.showSnackBar(
              const SnackBar(content: Text('Link copied.')),
            );
          },
        ),
        CardAction(
          key: const Key('room_menu_background'),
          label: 'Chat background…',
          icon: Icons.wallpaper_outlined,
          onTap: () {
            if (!host.mounted) return;
            showRoomBackgroundCard(
              host,
              id: roomId,
              name: displaySafeName(room.getLocalizedDisplayname()),
            );
          },
        ),
        CardAction(
          key: const Key('room_menu_settings'),
          label: isSpace ? 'Space settings…' : 'Settings…',
          icon: Icons.tune,
          onTap: () => RoomManageDialog.show(host, roomId),
        ),
        kContextDivider,
        CardAction(
          key: const Key('room_menu_leave'),
          label: 'Leave $noun…',
          icon: Icons.logout,
          danger: true,
          onTap: () async {
            final confirmed = await confirmRoomChange(
              host,
              title: 'Leave this $noun?',
              body: room.isDirectChat
                  ? 'The conversation stays with them, and they can message '
                        'you again.'
                  : 'It stays where it is for everybody else, and you can '
                        'come back if somebody invites you.',
              action: 'Leave',
            );
            if (!confirmed || !host.mounted) return;
            final messenger = ScaffoldMessenger.maybeOf(host);
            try {
              await ref.read(roomAdminProvider).leave(roomId);
              if (isSpace && ref.read(selectedSpaceIdProvider) == roomId) {
                ref.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
              }
            } catch (error) {
              messenger?.showSnackBar(
                SnackBar(content: Text('Could not leave: $error')),
              );
            }
          },
        ),
      ],
    );
  }
}

/// The room's notification level, changed in place: the card stays open, so
/// the choice can be seen to have taken.
class _NotifyChoice extends ConsumerWidget {
  const _NotifyChoice({required this.roomId, required this.host});

  final String roomId;
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(roomNotifyLevelProvider(roomId));
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
            child: Text('Notify me about', style: context.text.fieldLabel),
          ),
          SettingsChoice<RoomNotifyLevel>(
            key: const Key('room_menu_notify'),
            values: RoomNotifyLevel.values,
            selected: level,
            labelOf: (value) => value.label,
            onChanged: (value) async {
              final messenger = ScaffoldMessenger.maybeOf(host);
              try {
                await ref
                    .read(notificationRulesProvider)
                    .setRoomLevel(roomId, value);
              } catch (error) {
                messenger?.showSnackBar(
                  SnackBar(
                    content: Text('Could not change notifications: $error'),
                  ),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}
