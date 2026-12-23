// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../l10n/l10n.dart';
import '../../notifications/notification_rules.dart';
import '../../notifications/widgets/timed_mute_row.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../settings/widgets/settings_layout.dart';
import '../room_tags.dart';
import 'room_manage_dialog.dart';

/// Where a chat sits in your own list and how much of it notifies you.
///
/// Account data and push rules, so it follows you to other clients, nobody
/// else sees it, and it takes no power in the room.
class RoomPersonalSection extends ConsumerWidget {
  const RoomPersonalSection({
    super.key,
    required this.roomId,
    required this.busy,
    required this.run,
  });

  final String roomId;
  final bool busy;
  final RunChange run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(matrixTickProvider);
    final room = ref.watch(clientProvider).getRoomById(roomId);
    if (room == null) return const SizedBox.shrink();
    final unread =
        room.notificationCount > 0 || room.hasNewMessages || room.markedUnread;
    final placement = placementOf(room);
    final level = ref.watch(roomNotifyLevelProvider(roomId));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 22,
      children: [
        SettingsSection(
          title: l10n.list,
          children: [
            IgnorePointer(
              ignoring: busy,
              child: SettingsChoice<RoomPlacement>(
                key: const Key('room_manage_placement'),
                values: RoomPlacement.values,
                selected: placement,
                labelOf: (value) => value.label,
                onChanged: (value) {
                  if (value == placement) return;
                  run(() => setRoomPlacement(room, value));
                },
              ),
            ),
            const SizedBox(height: 6),
            SettingsActionRow(
              title: l10n.unread,
              trailing: TextButton(
                key: const Key('room_manage_unread'),
                onPressed: busy
                    ? null
                    : () => run(
                        () =>
                            unread ? markRoomRead(room) : room.markUnread(true),
                      ),
                child: Text(unread ? l10n.markRead : l10n.markUnread),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: l10n.notifyMeAbout,
          children: [
            SettingsRadioList<RoomNotifyLevel>(
              key: const Key('room_manage_notify'),
              values: RoomNotifyLevel.values,
              selected: level,
              labelOf: (value) => value.longLabel,
              detailOf: (value) => value.detail,
              onChanged: busy
                  ? null
                  : (value) {
                      if (value == level) return;
                      run(
                        () => ref
                            .read(notificationRulesProvider)
                            .setRoomLevel(roomId, value),
                      );
                    },
            ),
            const SizedBox(height: 6),
            TimedMuteRow(roomId: roomId, host: context, asSetting: true),
          ],
        ),
      ],
    );
  }
}
