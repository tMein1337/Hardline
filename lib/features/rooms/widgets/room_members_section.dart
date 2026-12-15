// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/matrix/room_permissions.dart';
import '../../../theme/theme_context.dart';
import '../../activity/widgets/user_context_menu.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../settings/widgets/settings_layout.dart';
import '../room_admin.dart';
import '../room_members.dart';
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
  });

  final String roomId;
  final bool isSpace;
  final bool busy;
  final RunChange run;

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

  String get _noun => widget.isSpace ? 'space' : 'room';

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

  Future<void> _admit(RoomMember member) => widget.run(
    () => ref.read(roomAdminProvider).admit(widget.roomId, member.userId),
    done: l10n.nameLet(member.name),
  );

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
        action: l10n.makeLabel(role.label),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('room_members_search'),
          controller: _search,
          style: context.text.inputText,
          decoration: InputDecoration(
            isDense: true,
            hintText: l10n.findSomebodyNameUser,
            prefixIcon: Icon(Icons.search, size: 16, color: colors.textFaint),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),

        // The list is already showing whoever sync has delivered. This says
        // whether that is everybody yet, because the difference is exactly
        // the people a member list is for: the ones who never speak.
        switch (load) {
          AsyncLoading() => Text(
            l10n.showingWhoHasBeen,
            style: context.text.timestamp,
          ),
          AsyncError(:final error) => Text(
            l10n.onlyPeopleWhoHave(error),
            style: context.text.timestamp.copyWith(color: colors.warning),
          ),
          _ => Text(_count(everybody, shown), style: context.text.timestamp),
        },
        const SizedBox(height: 8),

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
                            padding: const EdgeInsets.only(top: 8, bottom: 4),
                            child: Text(
                              '${standing.heading.toUpperCase()} · '
                              '${group.length}',
                              style: context.text.fieldLabel,
                            ),
                          ),
                        for (final member in group)
                          _MemberRow(
                            key: ValueKey(member.userId),
                            member: member,
                            open: _openUserId == member.userId,
                            busy: widget.busy,
                            onToggle: () => setState(
                              () => _openUserId = _openUserId == member.userId
                                  ? null
                                  : member.userId,
                            ),
                            onKick: () => _kick(member),
                            onAdmit: () => _admit(member),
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

  static String _count(RoomMemberList everybody, RoomMemberList shown) {
    final total = everybody.standing(MemberStanding.joined).length;
    final people = '$total ${total == 1 ? "person" : "people"}';
    return shown.members.length == everybody.members.length
        ? l10n.peopleHere(people)
        : l10n.memberscountMembersCount2Shown(
            shown.members.length,
            everybody.members.length,
          );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    super.key,
    required this.member,
    required this.open,
    required this.busy,
    required this.onToggle,
    required this.onKick,
    required this.onAdmit,
    required this.onBan,
    required this.onUnban,
    required this.onRole,
  });

  final RoomMember member;
  final bool open;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback onKick;
  final VoidCallback onAdmit;
  final VoidCallback onBan;
  final VoidCallback onUnban;
  final ValueChanged<RoomRole> onRole;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Hoverable(
          onTap: onToggle,
          builder: (context, hovered) => Container(
            key: Key('room_member_${member.userId}'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: open || hovered ? colors.listItemHover : null,
              borderRadius: BorderRadius.circular(context.metrics.rowRadius),
            ),
            child: Row(
              children: [
                MxAvatar(
                  name: member.name,
                  seed: member.userId,
                  mxcUri: member.avatarMxc,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.isSelf ? '${member.name} (you)' : member.name,
                        style: context.text.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      // The id, always. Two people can share a display name
                      // and this is the list somebody removes people from.
                      Text(
                        member.userId,
                        style: context.text.timestamp,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // Only said when it is not the ordinary one. A column of
                // "Member" down the side of a list is noise that hides the
                // two rows where it says something else.
                if (member.level != RoomRole.member.level &&
                    member.standing == MemberStanding.joined)
                  Text(
                    member.role,
                    style: context.text.timestamp.copyWith(
                      color: colors.accent,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(46, 4, 8, 10),
            child: _actions(context),
          ),
      ],
    );
  }

  Widget _actions(BuildContext context) {
    final colors = context.colors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (member.grantable.isNotEmpty) ...[
          Text(l10n.role, style: context.text.fieldLabel),
          const SizedBox(height: 6),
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
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.currentlyRoleLevelAnother(member.role),
                style: context.text.timestamp,
              ),
            ),
          const SizedBox(height: 10),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton.icon(
              onPressed: () => UserContextMenu.show(
                context,
                userId: member.userId,
                displayName: member.name,
                avatarMxc: member.avatarMxc,
              ),
              icon: const Icon(Icons.person_outline, size: 16),
              label: Text(l10n.profile),
            ),
            if (member.canAdmit)
              FilledButton.icon(
                key: Key('room_member_admit_${member.userId}'),
                onPressed: busy ? null : onAdmit,
                icon: const Icon(Icons.how_to_reg_outlined, size: 16),
                label: Text(l10n.let),
              ),
            if (member.canKick)
              OutlinedButton.icon(
                key: Key('room_member_kick_${member.userId}'),
                onPressed: busy ? null : onKick,
                icon: Icon(
                  Icons.person_remove_outlined,
                  size: 16,
                  color: colors.danger,
                ),
                label: Text(switch (member.standing) {
                  MemberStanding.invited => l10n.withdrawInvitation,
                  MemberStanding.knocking => l10n.decline,
                  _ => l10n.remove,
                }, style: TextStyle(color: colors.danger)),
              ),
            if (member.canBan)
              OutlinedButton.icon(
                key: Key('room_member_ban_${member.userId}'),
                onPressed: busy ? null : onBan,
                icon: Icon(Icons.block, size: 16, color: colors.danger),
                label: Text(l10n.ban, style: TextStyle(color: colors.danger)),
              ),
            if (member.canUnban)
              OutlinedButton.icon(
                key: Key('room_member_unban_${member.userId}'),
                onPressed: busy ? null : onUnban,
                icon: const Icon(Icons.lock_open, size: 16),
                label: Text(l10n.liftBan2),
              ),
          ],
        ),
        // Said rather than left as an absence, for the person who opened a
        // row expecting to be able to do something.
        if (!member.hasActions && !member.isSelf)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              member.standing == MemberStanding.joined
                  ? l10n.cannotRemoveThemChange
                  : l10n.thereNothingCanChange,
              style: context.text.timestamp,
            ),
          ),
      ],
    );
  }
}
