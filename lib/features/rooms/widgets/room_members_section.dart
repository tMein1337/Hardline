// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/matrix/room_permissions.dart';
import '../../../theme/theme_context.dart';
import '../../activity/widgets/user_context_menu.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../notifications/push_routes.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../settings/widgets/settings_layout.dart';
import '../room_admin.dart';
import '../join_requests.dart';
import '../room_members.dart';
import 'join_request_list.dart';
import 'room_general_section.dart' show DangerTextButton;
import 'room_manage_dialog.dart';
import '../../../l10n/l10n.dart';

/// Who is in a room, and what can be done about each of them.
///
/// The app had no member list anywhere. People were read out of rooms to
/// complete a mention and to fill the follow list, and nowhere could somebody
/// simply see who was in the room they were looking at — which is also why
/// there was nowhere to remove anybody from.
///
/// Every action is decided before the row is drawn (`RoomMember` carries the
/// answers), so a row offers exactly what the homeserver would accept from
/// this account for that person. For most people in most rooms that is
/// nothing, and the row is then just a name.
class RoomMembersSection extends ConsumerStatefulWidget {
  const RoomMembersSection({
    super.key,
    required this.roomId,
    required this.isSpace,
    required this.busy,
    required this.run,
    required this.side,
    required this.onInvite,
  });

  final String roomId;
  final bool isSpace;
  final bool busy;
  final RunChange run;

  /// The room left at both sides, inside which the list scrolls.
  final double side;

  /// Null when this account may not invite.
  final VoidCallback? onInvite;

  @override
  ConsumerState<RoomMembersSection> createState() => _RoomMembersSectionState();
}

class _RoomMembersSectionState extends ConsumerState<RoomMembersSection> {
  final _search = TextEditingController();

  /// Whose actions are open. One at a time: the list is a list, and a column
  /// of expanded rows is a form.
  String? _openUserId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String get _noun => widget.isSpace ? 'space' : 'chat';

  Future<void> _kick(RoomMember member) async {
    final confirmed = await confirmRoomChange(
      context,
      title: l10n.removeName(member.name),
      body: member.standing == MemberStanding.invited
          ? l10n.theirInvitationWithdrawnThey
          : l10n.kickBody(_noun),
      action: l10n.remove,
    );
    if (!confirmed || !mounted) return;
    await widget.run(
      () => ref.read(roomAdminProvider).kick(widget.roomId, member.userId),
      done: l10n.nameRemoved(member.name),
    );
  }

  Future<void> _ban(RoomMember member) async {
    final confirmed = await confirmRoomChange(
      context,
      title: l10n.banName(member.name),
      body: l10n.banBody(_noun),
      action: l10n.ban,
    );
    if (!confirmed || !mounted) return;
    await widget.run(
      () => ref.read(roomAdminProvider).ban(widget.roomId, member.userId),
      done: l10n.nameBanned(member.name),
    );
  }

  /// Not asked about first: nothing is lost, they can ask again.
  Future<void> _decline(RoomMember member) => _answer(
    member,
    () => widget.run(
      () => ref.read(roomAdminProvider).kick(widget.roomId, member.userId),
      done: l10n.nameDeclined(member.name),
    ),
  );

  Future<void> _admit(RoomMember member) => _answer(
    member,
    () => widget.run(
      () => ref.read(roomAdminProvider).admit(widget.roomId, member.userId),
      done: l10n.nameLet(member.name),
    ),
  );

  /// Requests with an answer that sync has not brought yet.
  final _answered = <(String userId, DateTime? askedAt)>{};

  (String, DateTime?) _requestOf(RoomMember member) => (
    member.userId,
    ref.read(joinRequestLogProvider)[widget.roomId]?[member.userId]?.askedAt,
  );

  Future<void> _answer(RoomMember member, Future<bool> Function() run) async {
    final request = _requestOf(member);
    if (await run() && mounted) setState(() => _answered.add(request));
  }

  Future<void> _unban(RoomMember member) => widget.run(
    () => ref.read(roomAdminProvider).unban(widget.roomId, member.userId),
    done: l10n.banLifted(member.name, _noun),
  );

  Future<void> _setRole(RoomMember member, RoomRole role, int ownLevel) async {
    // The two changes nobody can take back themselves. Everything else about
    // a role can be put right by the person who made it.
    if (member.isSelf) {
      final confirmed = await confirmRoomChange(
        context,
        title: l10n.stepDownLabel(role.label),
        body: l10n.loweringOwnRoleWill,
        action: l10n.stepDown,
      );
      if (!confirmed || !mounted) return;
    } else if (role.level >= ownLevel) {
      final confirmed = await confirmRoomChange(
        context,
        title: l10n.makeRoleQuestion(member.name, role.name),
        body: l10n.sameRoleYoursNobody,
        action: l10n.makeRole(role.name),
      );
      if (!confirmed || !mounted) return;
    }

    await widget.run(
      () => ref
          .read(roomAdminProvider)
          .setLevel(widget.roomId, member.userId, role.level),
      done: l10n.nowRole(member.name, role.name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final load = ref.watch(roomMembersLoadProvider(widget.roomId));
    final everybody = ref.watch(roomMembersProvider(widget.roomId));
    final shown = everybody.matching(_search.text);
    final ownLevel =
        ref.watch(roomAdminInfoProvider(widget.roomId))?.ownLevel ?? 0;

    final note = settingsNoteStyle(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(widget.side, 4, widget.side, 10),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                // Only a filter, nothing that could be lost.
                child: UnsavedInput(
                  unsaved: () => false,
                  child: TextField(
                    key: const Key('room_members_search'),
                    controller: _search,
                    style: context.text.inputText,
                    decoration: settingsFieldDecoration(
                      context,
                      hint: l10n.nameUserID,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
              if (widget.onInvite != null)
                TextButton(
                  key: const Key('room_manage_invite'),
                  onPressed: widget.busy ? null : widget.onInvite,
                  child: Text(l10n.inviteEllipsis),
                ),
            ],
          ),
        ),

        // The list is already showing whoever sync has delivered. This says
        // while that is not everybody, because the difference is exactly the
        // people a member list is for: the ones who never speak.
        if (load.isLoading || load.hasError)
          Padding(
            padding: EdgeInsets.fromLTRB(widget.side, 0, widget.side, 8),
            child: Text(
              load.hasError
                  ? l10n.onlyPeopleWhoHave(load.error!)
                  : l10n.showingWhoHasBeen,
              style: load.hasError
                  ? note.copyWith(color: colors.warning)
                  : note,
            ),
          ),

        Expanded(
          child: shown.members.isEmpty
              ? Center(
                  child: Text(
                    _search.text.trim().isEmpty
                        ? l10n.nobodyShow
                        : l10n.nobodyHereMatches,
                    style: context.text.subtitle,
                  ),
                )
              : ListView(
                  padding: EdgeInsets.fromLTRB(
                    widget.side - 10,
                    0,
                    widget.side - 10,
                    16,
                  ),
                  children: [
                    for (final standing in MemberStanding.values)
                      if (shown.standing(standing) case final group
                          when group.isNotEmpty) ...[
                        // A heading only where there is something to tell
                        // apart. A room where everybody is simply in it does
                        // not need to be told so.
                        if (standing != MemberStanding.joined ||
                            shown.members.length != group.length)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 14, 10, 4),
                            child: Text(
                              '${standing.heading.toUpperCase()} · '
                              '${group.length}',
                              style: context.text.fieldLabel.copyWith(
                                fontSize: context.text.sized(12),
                                letterSpacing: 0.72,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        for (final member in group)
                          _MemberRow(
                            key: ValueKey(member.userId),
                            member: member,
                            open: _openUserId == member.userId,
                            busy: widget.busy,
                            answered: _answered.contains(_requestOf(member)),
                            onToggle: () => setState(
                              () => _openUserId = _openUserId == member.userId
                                  ? null
                                  : member.userId,
                            ),
                            onKick: () => _kick(member),
                            onAdmit: () => _admit(member),
                            onDecline: () => _decline(member),
                            onBan: () => _ban(member),
                            onUnban: () => _unban(member),
                            onRole: (role) => _setRole(member, role, ownLevel),
                          ),
                      ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    super.key,
    required this.member,
    required this.open,
    required this.busy,
    required this.answered,
    required this.onToggle,
    required this.onKick,
    required this.onAdmit,
    required this.onDecline,
    required this.onBan,
    required this.onUnban,
    required this.onRole,
  });

  final RoomMember member;
  final bool open;
  final bool busy;
  final bool answered;
  final VoidCallback onToggle;
  final VoidCallback onKick;
  final VoidCallback onAdmit;
  final VoidCallback onDecline;
  final VoidCallback onBan;
  final VoidCallback onUnban;
  final ValueChanged<RoomRole> onRole;

  @override
  Widget build(BuildContext context) {
    final buttons = member.standing == MemberStanding.knocking
        ? JoinRequestButtons(
            userId: member.userId,
            canLetIn: member.canAdmit,
            canDecline: member.canKick,
            onLetIn: busy || answered ? null : onAdmit,
            onDecline: busy || answered ? null : onDecline,
          )
        : null;
    if (buttons == null) return _row(context, null, narrow: false);
    // Under the name where that would be left with too little.
    return LayoutBuilder(
      builder: (context, box) =>
          _row(context, buttons, narrow: box.maxWidth < 440),
    );
  }

  Widget _row(BuildContext context, Widget? buttons, {required bool narrow}) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      margin: const EdgeInsets.only(bottom: 2),
      decoration: ShapeDecoration(
        color: colors.textHeader.withValues(alpha: open ? 0.05 : 0),
        shape: context.shapes.rounded(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Hoverable(
            focusable: true,
            onTap: onToggle,
            builder: (context, hovered) => Container(
              key: Key('room_member_${member.userId}'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: ShapeDecoration(
                color: colors.textHeader.withValues(alpha: hovered ? 0.06 : 0),
                shape: context.shapes.rounded(12),
              ),
              child: Row(
                spacing: 12,
                children: [
                  MxAvatar(
                    name: member.name,
                    seed: member.userId,
                    mxcUri: member.avatarMxc,
                    size: 32,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          member.isSelf
                              ? l10n.nameYou(member.name)
                              : member.name,
                          style: context.text.messageBody.copyWith(
                            fontWeight: FontWeight.w500,
                            color: colors.textHeader,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        // The id, always. Two people can share a display name
                        // and this is the list somebody removes people from.
                        Text(
                          member.userId,
                          style: context.text.timestamp.copyWith(
                            color: colors.textMuted,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (narrow && buttons != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: buttons,
                          ),
                      ],
                    ),
                  ),
                  // Only said when it is not the ordinary one. A column of
                  // "Member" down the side of a list is noise that hides the
                  // two rows where it says something else.
                  if (member.level != RoomRole.member.level &&
                      member.standing == MemberStanding.joined)
                    Text(
                      member.role,
                      style: context.text.subtitle.copyWith(
                        fontSize: context.text.sized(12.5),
                        color: colors.textMuted,
                      ),
                    ),
                  if (!narrow) ?buttons,
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(54, 4, 10, 12),
              child: _actions(context),
            ),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      if (member.grantable.isNotEmpty) ...[
        IgnorePointer(
          ignoring: busy,
          child: SettingsChoice<RoomRole?>(
            // Their current role among the ones on offer, so the row reads
            // as "this, and it could be that" rather than as a list of
            // things they are not.
            values: [
              for (final role in RoomRole.values)
                if (role.level == member.level ||
                    member.grantable.contains(role))
                  role,
            ],
            selected: RoomRole.at(member.level),
            labelOf: (role) => role!.label,
            onChanged: (role) {
              if (role != null && role.level != member.level) onRole(role);
            },
          ),
        ),
        if (RoomRole.at(member.level) == null)
          Text(
            l10n.currentlyRoleLevelAnother(member.role),
            style: settingsNoteStyle(context),
          ),
      ],
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          TextButton(
            onPressed: () => UserContextMenu.show(
              context,
              userId: member.userId,
              displayName: member.name,
              avatarMxc: member.avatarMxc,
            ),
            child: Text(l10n.profile),
          ),
          if (member.canKick && member.standing != MemberStanding.knocking)
            DangerTextButton(
              key: Key('room_member_kick_${member.userId}'),
              onPressed: busy ? null : onKick,
              label: switch (member.standing) {
                MemberStanding.invited => l10n.withdrawInvitation,
                _ => l10n.removeEllipsis,
              },
            ),
          if (member.canBan)
            DangerTextButton(
              key: Key('room_member_ban_${member.userId}'),
              onPressed: busy ? null : onBan,
              label: l10n.banEllipsis,
            ),
          if (member.canUnban)
            TextButton(
              key: Key('room_member_unban_${member.userId}'),
              onPressed: busy ? null : onUnban,
              child: Text(l10n.liftBan2),
            ),
        ],
      ),
      // Said rather than left as an absence, for the person who opened a
      // row expecting to be able to do something.
      if (!member.hasActions && !member.isSelf)
        Text(
          member.standing == MemberStanding.joined
              ? l10n.cannotRemoveThemChange
              : l10n.thereNothingCanChange,
          style: settingsNoteStyle(context),
        ),
    ],
  );
}
