// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/group_chats.dart';
import '../../../core/matrix/room_capabilities.dart';
import '../../../core/matrix/room_permissions.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../core/util/display_name.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/context_card.dart';
import '../../common/notice.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../settings/widgets/settings_layout.dart';
import '../../shell/selection_providers.dart';
import '../room_admin.dart';
import '../room_members.dart';
import '../space_moderation.dart';
import 'room_manage_dialog.dart';
import '../../common/emoji_text.dart';

/// Somebody a menu was opened on, loaded once: lazy loading leaves out who has
/// not said anything lately, and whether they can be removed is not known
/// before.
final _memberLoadProvider = FutureProvider.autoDispose
    .family<void, ({String roomId, String userId})>((ref, who) async {
      final room = ref.watch(clientProvider).getRoomById(who.roomId);
      if (room != null) await loadMember(room, who.userId);
    }, retry: (_, _) => null);

/// What this account may do about [userId] in [roomId], at the end of the
/// right-click card on them: their role, removing, banning.
///
/// Holds only what the homeserver would accept. For most people in most rooms
/// that is nothing, and then there is no heading either.
class ModerationRows extends ConsumerWidget {
  const ModerationRows({
    super.key,
    required this.roomId,
    required this.userId,
    required this.name,
  });

  final String roomId;
  final String userId;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(matrixTickProvider);
    ref.watch(_memberLoadProvider((roomId: roomId, userId: userId)));
    final room = ref.watch(clientProvider).getRoomById(roomId);
    // The two in a direct chat are equals; leaving is the way out of it.
    if (room == null ||
        room.isDirectChat ||
        room.membership != Membership.join ||
        userId == room.client.userID) {
      return const SizedBox.shrink();
    }

    final standing = room
        .getState(EventTypes.RoomMember, userId)
        ?.asUser(room)
        .membership;
    final roles = standing == Membership.join
        ? grantableRoles(room, userId)
        : const <RoomRole>[];
    // Not the row the card was opened from: it goes when the person does.
    final host = Navigator.of(context, rootNavigator: true).context;

    final rows = [
      if (roles.isNotEmpty)
        Builder(
          builder: (row) => ContextMenuRow(
            action: CardAction(
              key: const Key('moderate_role'),
              label: l10n.role,
              icon: Icons.shield_outlined,
              opensMenu: true,
              onTap: () => _chooseRole(row, host, room, roles),
            ),
          ),
        ),
      if (canKickMember(room, userId))
        ContextMenuRow(
          action: CardAction(
            key: const Key('moderate_remove'),
            label: switch (standing) {
              Membership.invite => l10n.withdrawInvitation,
              Membership.knock => l10n.decline,
              _ => l10n.removeEllipsis,
            },
            icon: Icons.person_remove_outlined,
            danger: true,
            onTap: () => _expel(host, room, Expulsion.remove, standing),
          ),
        ),
      if (canBanMember(room, userId))
        ContextMenuRow(
          action: CardAction(
            key: const Key('moderate_ban'),
            label: l10n.banEllipsis,
            icon: Icons.gavel_outlined,
            danger: true,
            onTap: () => _expel(host, room, Expulsion.ban, standing),
          ),
        ),
      if (canUnbanMember(room, userId))
        ContextMenuRow(
          action: CardAction(
            key: const Key('moderate_unban'),
            label: l10n.liftBan2,
            icon: Icons.lock_open_outlined,
            onTap: () => _unban(host),
          ),
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();

    final roomName = displaySafeName(room.shownName());
    return Column(
      key: const Key('moderation_rows'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ContextDivider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 3, 10, 3),
          child: EmojiText(
            isGroupChat(room)
                ? l10n.moderateInGroup(roomName)
                : l10n.moderateInRoom(roomName),
            style: context.text.timestamp,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ...rows,
      ],
    );
  }

  /// Offers the roles beside [row], and closes its menu once one is taken.
  Future<void> _chooseRole(
    BuildContext row,
    BuildContext host,
    Room room,
    List<RoomRole> roles,
  ) async {
    final current = room.getPowerLevelByUserId(userId).level;
    final box = row.findRenderObject()! as RenderBox;
    RoomRole? chosen;
    await showContextCard<void>(
      row,
      width: 170,
      beside: box.localToGlobal(Offset.zero) & box.size,
      builder: (_) => ContextMenuCard(
        key: const Key('moderate_roles'),
        actions: [
          for (final role in RoomRole.values)
            if (role.level == current || roles.contains(role))
              CardAction(
                key: Key('moderate_role_${role.name}'),
                label: role.label,
                checked: role.level == current,
                onTap: () => chosen = role,
              ),
        ],
      ),
    );
    final role = chosen;
    if (role == null) return;
    if (row.mounted) Navigator.of(row).pop();
    if (role.level == current || !host.mounted) return;

    final admin = _adminOf(host);
    final notices = Notices.maybeOf(host);
    final confirmed = await confirmRole(
      host,
      name: name,
      isSelf: false,
      role: role,
      ownLevel: room.ownPowerLevel.level,
    );
    if (!confirmed) return;
    await _run(
      notices,
      () => admin.setLevel(roomId, userId, role.level),
      done: l10n.nowRole(name, role.name),
    );
  }

  Future<void> _unban(BuildContext host) => _run(
    Notices.maybeOf(host),
    () => _adminOf(host).unban(roomId, userId),
    done: l10n.banLifted(name, 'chat'),
  );

  Future<void> _expel(
    BuildContext host,
    Room room,
    Expulsion expulsion,
    Membership? standing,
  ) async {
    final providers = ProviderScope.containerOf(host, listen: false);
    final notices = Notices.maybeOf(host);
    final space = spaceToExpelFrom(
      room,
      userId,
      expulsion,
      preferred: providers.read(selectedSpaceIdProvider),
    );
    final answer = await showDialog<_ExpelAnswer>(
      context: host,
      builder: (_) => _ExpelDialog(
        name: name,
        expulsion: expulsion,
        invited: standing == Membership.invite,
        roomLabel: isGroupChat(room)
            ? displaySafeName(room.shownName())
            : l10n.onlyRoom(displaySafeName(room.shownName())),
        space: space == null
            ? null
            : displaySafeName(space.getLocalizedDisplayname()),
      ),
    );
    if (answer == null || !host.mounted) return;

    if (space != null && answer.wholeSpace) {
      await _expelFromSpace(host, notices, space, expulsion, answer.reason);
      return;
    }
    final admin = providers.read(roomAdminProvider);
    await _run(
      notices,
      () => expulsion == Expulsion.ban
          ? admin.ban(roomId, userId, reason: answer.reason)
          : admin.kick(roomId, userId, reason: answer.reason),
      done: expulsion == Expulsion.ban
          ? l10n.nameBanned(name)
          : l10n.nameRemoved(name),
    );
  }

  Future<void> _expelFromSpace(
    BuildContext host,
    Notices? notices,
    Room space,
    Expulsion expulsion,
    String? reason,
  ) async {
    final result = await expelFromSpace(
      space,
      userId,
      expulsion,
      reason: reason,
    );
    final spaceName = displaySafeName(space.getLocalizedDisplayname());
    final rooms = [
      if (result.spaceFailed && result.changed == 0) spaceName,
      ...result.leftOut,
    ];
    final leftOut = [
      rooms.length > _namedRooms
          ? l10n.andMoreRooms(
              rooms.take(_namedRooms).join(', '),
              rooms.length - _namedRooms,
            )
          : rooms.join(', '),
      if (result.notJoined > 0) l10n.roomsYouAreNotIn(result.notJoined),
    ].where((part) => part.isNotEmpty);
    final rest = leftOut.isEmpty ? '' : l10n.leftOutRooms(leftOut.join(', '));
    // A notice holds three lines.
    final showAll = rooms.length > _namedRooms
        ? NoticeAction(
            label: l10n.showAll,
            onPressed: () {
              if (host.mounted) _showLeftOut(host, rooms);
            },
          )
        : null;
    const reading = Duration(seconds: 8);

    final error = result.error;
    if (result.changed == 0 && rooms.isNotEmpty) {
      notices?.failed(
        error == null ? rest : _describe(error),
        action: showAll,
        duration: reading,
      );
    } else if (result.spaceFailed) {
      notices?.failed(
        [
          l10n.onlyInRoomsOfSpace(result.changed, spaceName),
          if (rest.isNotEmpty) rest,
          if (error != null) _describe(error),
        ].join(' '),
        action: showAll,
        duration: reading,
      );
    } else {
      final done = expulsion == Expulsion.ban
          ? l10n.nameBannedFromSpace(name, spaceName)
          : l10n.nameRemovedFromSpace(name, spaceName);
      rest.isEmpty
          ? notices?.done(done)
          : notices?.info('$done $rest', action: showAll, duration: reading);
    }
  }

  /// How many of the rooms left out a notice names.
  static const _namedRooms = 3;

  static Future<void> _showLeftOut(BuildContext host, List<String> rooms) =>
      showDialog<void>(
        context: host,
        builder: (context) => SettingsDialog(
          key: const Key('left_out_rooms'),
          title: l10n.leftOutTitle,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.close),
            ),
          ],
          children: [SettingsDialogText(rooms.join('\n'))],
        ),
      );

  static RoomAdmin _adminOf(BuildContext host) =>
      ProviderScope.containerOf(host, listen: false).read(roomAdminProvider);

  static Future<void> _run(
    Notices? notices,
    Future<void> Function() change, {
    required String done,
  }) async {
    try {
      await change();
      notices?.done(done);
    } catch (error) {
      notices?.failed(_describe(error));
    }
  }

  static String _describe(Object error) =>
      error is MatrixException && error.error == MatrixError.M_FORBIDDEN
      ? l10n.homeserverRefusedMayNot
      : '$error';
}

/// Asks before the two role changes nobody can take back themselves: stepping
/// down, and making somebody an equal. Everything else about a role can be put
/// right by the person who made it, and is not asked about.
Future<bool> confirmRole(
  BuildContext context, {
  required String name,
  required bool isSelf,
  required RoomRole role,
  required int ownLevel,
}) async {
  if (isSelf) {
    return confirmRoomChange(
      context,
      title: l10n.stepDownLabel(role.label),
      body: l10n.loweringOwnRoleWill,
      action: l10n.stepDown,
    );
  }
  if (role.level < ownLevel) return true;
  return confirmRoomChange(
    context,
    title: l10n.makeRoleQuestion(name, role.name),
    body: l10n.sameRoleYoursNobody,
    action: l10n.makeRole(role.name),
  );
}

typedef _ExpelAnswer = ({bool wholeSpace, String? reason});

/// Asks before removing or banning somebody: where, and why.
class _ExpelDialog extends StatefulWidget {
  const _ExpelDialog({
    required this.name,
    required this.expulsion,
    required this.invited,
    required this.roomLabel,
    required this.space,
  });

  final String name;
  final Expulsion expulsion;

  /// They have not answered their invitation yet, which this takes back.
  final bool invited;

  final String roomLabel;

  /// The space it can be done in as a whole, or null where it cannot.
  final String? space;

  @override
  State<_ExpelDialog> createState() => _ExpelDialogState();
}

class _ExpelDialogState extends State<_ExpelDialog> {
  final _reason = TextEditingController();
  bool _wholeSpace = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _confirm() {
    final reason = _reason.text.trim();
    Navigator.of(context).pop<_ExpelAnswer>((
      wholeSpace: _wholeSpace,
      reason: reason.isEmpty ? null : reason,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ban = widget.expulsion == Expulsion.ban;
    final kind = _wholeSpace ? 'space' : 'chat';
    return SettingsDialog(
      key: const Key('expel_dialog'),
      title: ban ? l10n.banName(widget.name) : l10n.removeName(widget.name),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('expel_confirm'),
          style: dangerButtonStyle(context),
          onPressed: _confirm,
          child: Text(ban ? l10n.ban : l10n.remove),
        ),
      ],
      children: [
        SettingsDialogText(
          ban
              ? l10n.banBody(kind)
              : widget.invited && !_wholeSpace
              ? l10n.theirInvitationWithdrawnThey
              : l10n.kickBody(kind),
        ),
        if (widget.space case final space?)
          SettingsChoice<bool>(
            key: const Key('expel_scope'),
            values: const [false, true],
            selected: _wholeSpace,
            labelOf: (whole) =>
                whole ? l10n.allOfSpace(space) : widget.roomLabel,
            onChanged: (whole) => setState(() => _wholeSpace = whole),
          ),
        TextField(
          key: const Key('expel_reason'),
          controller: _reason,
          style: context.text.inputText,
          decoration: settingsFieldDecoration(
            context,
            hint: l10n.reasonOptionalEverybodySees,
          ),
        ),
      ],
    );
  }
}
