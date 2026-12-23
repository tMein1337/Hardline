// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/matrix/room_permissions.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../settings/widgets/settings_menu_button.dart';
import '../room_admin.dart';
import 'room_manage_dialog.dart';
import '../../../l10n/l10n.dart';

/// Which role each kind of action needs.
///
/// Readable by everybody in the room and changeable by very few, and it is
/// worth showing to the many: "why can I not rename this" has an answer, and
/// this is where it is.
///
/// Each row is checked on its own. Being allowed to edit permissions is not
/// being allowed to edit all of them — an entry already above somebody's own
/// role is out of their reach, and nobody can set one higher than they hold.
/// A moderator given the right to change permissions sees the admin-only rows
/// as text and the rest as controls with Admin missing.
class RoomPermissionsSection extends ConsumerWidget {
  const RoomPermissionsSection({
    super.key,
    required this.roomId,
    required this.info,
    required this.busy,
    required this.run,
  });

  final String roomId;
  final RoomAdminInfo info;
  final bool busy;
  final RunChange run;

  Future<void> _set(
    BuildContext context,
    WidgetRef ref,
    RoomPermission permission,
    RoomRole role,
  ) async {
    // The one row that can lock its own door. Raising what changing
    // permissions needs to above your own role is refused by the server;
    // lowering it to Member is accepted, and hands the whole page to everybody.
    if (permission == RoomPermission.permissions && role == RoomRole.member) {
      if (!context.mounted) return;
      final confirmed = await confirmRoomChange(
        context,
        title: l10n.letEveryMemberChange,
        body: l10n.anybodyHereCouldThen,
        action: l10n.letThem,
      );
      if (!confirmed || !context.mounted) return;
    }

    await run(
      () => ref
          .read(roomAdminProvider)
          .setPermission(roomId, permission, role.level),
    );
  }

  /// The ones about people, which come first. The rest are about the room.
  static const _people = {
    RoomPermission.invite,
    RoomPermission.kick,
    RoomPermission.ban,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget row(RoomPermission permission, int level) => _PermissionRow(
      permission: permission,
      level: level,
      // The roles this account could set this row to. Empty means the row is
      // out of reach altogether.
      settable: [
        for (final role in RoomRole.values)
          if (info.canSetPermission(permission, role.level)) role,
      ],
      busy: busy,
      onChanged: (role) => _set(context, ref, permission, role),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 22,
      children: [
        SettingsDialogText(
          l10n.lowestRoleNeeded(roleLabel(info.ownLevel)),
          small: true,
        ),
        for (final (title, people) in [
          (l10n.people, true),
          (info.isSpace ? l10n.space : l10n.chat, false),
        ])
          SettingsSection(
            title: title,
            children: [
              for (final MapEntry(key: permission, value: level)
                  in info.permissions.entries)
                if (_people.contains(permission) == people)
                  row(permission, level),
            ],
          ),
      ],
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.permission,
    required this.level,
    required this.settable,
    required this.busy,
    required this.onChanged,
  });

  final RoomPermission permission;
  final int level;
  final List<RoomRole> settable;
  final bool busy;
  final ValueChanged<RoomRole> onChanged;

  @override
  Widget build(BuildContext context) {
    final current = RoomRole.at(level);
    return SettingsActionRow(
      key: Key('room_permission_${permission.name}'),
      title: permission.label,
      subtitle: permission.detail,
      trailing: settable.isEmpty
          ? SettingsValue(roleLabel(level))
          : IgnorePointer(
              ignoring: busy,
              child: SizedBox(
                width: 132,
                child: SettingsMenuButton<RoomRole?>(
                  expanded: true,
                  menuWidth: 160,
                  values: settable,
                  selected: current,
                  // A level between the named ones is said as what it is.
                  labelOf: (role) => role?.label ?? roleLabel(level),
                  onChanged: (role) {
                    if (role != null && role != current) onChanged(role);
                  },
                ),
              ),
            ),
    );
  }
}
