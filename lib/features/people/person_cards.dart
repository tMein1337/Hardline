// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../core/matrix/hardline_client.dart';
import '../chat/report_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Room;

import '../../core/matrix/room_permissions.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../core/providers/own_profile_provider.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_prefs_controller.dart';
import '../activity/shared_rooms_provider.dart';
import '../common/context_card.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../rooms/widgets/room_manage_dialog.dart';
import '../rooms/widgets/moderation_rows.dart';
import '../rooms/widgets/room_menu.dart';
import '../settings/settings_screen.dart';
import '../shell/chat_windows.dart';
import '../shell/floating/dock_entries_provider.dart';
import '../shell/floating/pinned_dms.dart';
import '../shell/floating/space_order.dart';
import 'person_actions.dart';
import 'presence_provider.dart';
import '../../l10n/l10n.dart';
import '../../theme/app_layout.dart';
import '../common/emoji_text.dart';

/// Who a card is about.
@immutable
class PersonRef {
  const PersonRef({
    required this.userId,
    required this.displayName,
    this.avatarMxc,
    this.directRoomId,
    this.roomId,
  });

  final String userId;
  final String displayName;
  final String? avatarMxc;

  /// The direct chat the person was opened from, if any: its settings are
  /// offered too, since a chat row is a person and a room at once.
  final String? directRoomId;

  /// The room they were met in, if any: a member of its list, the sender of a
  /// message. Moderating them means in there, whatever else is on screen.
  final String? roomId;
}

/// A left click on a person: the profile card.
Future<void> openPerson(BuildContext context, PersonRef person) =>
    showProfileCard(context, person);

/// The right-click card for a person, at the mouse.
Future<void> showPersonMenu(BuildContext context, PersonRef person) =>
    showContextCard(
      context,
      width: 260,
      builder: (_) => _PersonMenu(person: person, host: context),
    );

/// The left-click card for a person: who they are and the common actions.
Future<void> showProfileCard(BuildContext context, PersonRef person) =>
    showContextCard(
      context,
      width: 300,
      builder: (_) => _ProfileCard(person: person, host: context),
    );

class _PersonMenu extends ConsumerWidget {
  const _PersonMenu({required this.person, required this.host});

  final PersonRef person;

  /// Where the card was opened from: it closes before an action runs, so
  /// the actions use this context instead of the card's.
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSelf = ref.watch(ownUserIdProvider) == person.userId;
    final following = ref
        .watch(activityPrefsProvider)
        .isFollowing(person.userId);
    final client = ref.watch(clientProvider);
    final openRoom = roomIdHere(context, ref);
    final directRoom = person.directRoomId == null
        ? null
        : roomToShow(client, person.directRoomId!);

    return ContextMenuCard(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
        child: Row(
          children: [
            MxAvatar(
              name: person.displayName,
              seed: person.userId,
              mxcUri: person.avatarMxc,
              size: 36,
            ),
            const SizedBox(width: 10),
            Expanded(child: _NameAndId(person: person, small: true)),
          ],
        ),
      ),
      actions: [
        if (directRoom != null) readStateAction(host, directRoom),
        kContextDivider,
        CardAction(
          key: const Key('person_menu_profile'),
          label: l10n.viewProfile,
          icon: Icons.account_circle_outlined,
          onTap: () => showProfileCard(host, person),
        ),
        if (!isSelf)
          CardAction(
            key: const Key('person_menu_message'),
            label: l10n.sendMessage,
            icon: Icons.chat_bubble_outline,
            onTap: () => messagePerson(
              host,
              person.userId,
              name: person.displayName,
              avatarMxc: person.avatarMxc,
            ),
          ),
        if (canMentionIn(client, openRoom) && openRoom != person.directRoomId)
          CardAction(
            label: l10n.mention,
            icon: Icons.alternate_email,
            // This card's own context: whatever opened it may be gone by now.
            onTap: () =>
                mentionPerson(context, ref, openRoom!, person.displayName),
          ),
        if (!isSelf)
          CardAction(
            key: const Key('person_menu_follow'),
            label: following ? l10n.unfollow : l10n.followActivity,
            icon: following
                ? Icons.notifications_off_outlined
                : Icons.notifications_active_outlined,
            onTap: () => ref
                .read(activityPrefsProvider.notifier)
                .toggleFollow(person.userId),
          ),
        CardAction(
          label: l10n.copyUserID,
          icon: Icons.copy_all_outlined,
          onTap: () => copyUserId(host, person.userId),
        ),
        if (!isSelf) ...[
          kContextDivider,
          if (client.ignoredUsers.contains(person.userId))
            CardAction(
              key: const Key('person_menu_unignore'),
              label: l10n.stopIgnoring,
              icon: Icons.visibility_outlined,
              onTap: () => unignorePerson(host, ref, person.userId),
            )
          else
            CardAction(
              key: const Key('person_menu_ignore'),
              label: l10n.ignore2,
              icon: Icons.block,
              danger: true,
              onTap: () =>
                  ignorePerson(host, ref, person.userId, person.displayName),
            ),
          CardAction(
            key: const Key('person_menu_report'),
            label: l10n.report2,
            icon: Icons.flag_outlined,
            danger: true,
            onTap: () => reportContent(
              host,
              client: client,
              target: ReportTarget.person,
              roomId: openRoom ?? '',
              userId: person.userId,
            ),
          ),
        ],
        if (person.directRoomId case final roomId?) ...[
          kContextDivider,
          ...chatPinActions(ref, roomId, people: true),
          if (directRoom != null)
            ...roomListActions(
              host,
              directRoom,
            ).where((a) => a != kContextDivider),
          CardAction(
            label: l10n.chatSettings2,
            icon: Icons.tune,
            onTap: () => RoomManageDialog.show(host, roomId),
          ),
        ],
      ],
      footer: switch (person.roomId) {
        final roomId? => ModerationRows(
          roomId: roomId,
          userId: person.userId,
          name: person.displayName,
        ),
        null => null,
      },
    );
  }
}

/// Pin or unpin a chat in each pin zone it can go to: the drag into a zone,
/// for keyboards and for anyone who would rather not drag. The person menu
/// and the room menu both offer them.
///
/// Only [people] go to the top of Home. The phone layout shows the dock in
/// its spaces sheet, but has no top zone.
List<CardAction> chatPinActions(
  WidgetRef ref,
  String roomId, {
  required bool people,
}) => [
  for (final zone
      in people && !ref.watch(phoneLayoutActiveProvider)
          ? const [PinZone.top, PinZone.dock]
          : const [PinZone.dock])
    _pinAction(ref, zone, roomId),
  // Among the spaces of the dock, below its pin zone.
  if (ref.watch(dockListProvider).items.any((item) => item.id == roomId))
    _removeFromDock(ref, roomId),
];

CardAction _removeFromDock(WidgetRef ref, String roomId) {
  // Read now, as in [_pinAction].
  final docked = ref.read(dockedChatsProvider.notifier);
  return CardAction(
    key: const Key('person_menu_remove_dock'),
    label: l10n.removeFromDock,
    icon: Icons.remove_circle_outline,
    onTap: () => docked.remove(roomId),
  );
}

/// Pin a space to the dock, or unpin it.
CardAction spacePinAction(WidgetRef ref, String spaceId) =>
    _pinAction(ref, PinZone.dock, spaceId);

CardAction _pinAction(WidgetRef ref, PinZone zone, String roomId) {
  // Read now: the card is gone by the time an action runs.
  final pins = ref.read(pinsOf(zone).notifier);
  final pinned = ref.watch(pinsOf(zone)).contains(roomId);
  final top = zone == PinZone.top;
  return CardAction(
    key: Key('person_menu_${pinned ? 'unpin' : 'pin'}_${zone.name}'),
    label: switch ((pinned, top)) {
      (true, true) => l10n.unpinFromTop,
      (true, false) => l10n.unpinFromDock,
      (false, true) => l10n.pinToTop,
      (false, false) => l10n.pinToDock,
    },
    icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
    onTap: () => pinned ? pins.unpin(roomId) : pins.toggle(roomId),
  );
}

/// Avatar, name, id, presence, status, role and rooms in common, then
/// Message, Call, Mention and More.
class _ProfileCard extends ConsumerWidget {
  const _ProfileCard({required this.person, required this.host});

  final PersonRef person;

  /// Where the card was opened from: it closes before an action runs, so
  /// the actions use this context instead of the card's.
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final isSelf = ref.watch(ownUserIdProvider) == person.userId;
    final presence = ref.watch(presenceProvider(person.userId)).value;
    final (presenceLabel, dot) = presenceLook(presence, colors);
    final status = presence?.statusMsg?.trim() ?? '';
    final common = isSelf
        ? 0
        : ref.watch(sharedRoomsProvider(person.userId)).length;
    final client = ref.watch(clientProvider);
    final openRoomId = roomIdHere(context, ref);
    ref.watch(matrixTickProvider);
    final Room? room = openRoomId == null
        ? null
        : roomToShow(client, openRoomId);
    final level = room?.getPowerLevelByUserId(person.userId).level ?? 0;

    final chips = [
      if (room != null && level > 0) l10n.roleHere(roleLabel(level)),
      if (common > 0) l10n.roomsInCommon(common),
    ];

    final actions = <(IconData, String, VoidCallback)>[
      if (!isSelf) ...[
        (
          Icons.chat_bubble_outline,
          l10n.message,
          () => messagePerson(
            host,
            person.userId,
            name: person.displayName,
            avatarMxc: person.avatarMxc,
          ),
        ),
        (
          Icons.call_outlined,
          l10n.call,
          () => callPerson(
            host,
            person.userId,
            name: person.displayName,
            avatarMxc: person.avatarMxc,
          ),
        ),
      ],
      if (canMentionIn(client, openRoomId) && openRoomId != person.directRoomId)
        (
          Icons.alternate_email,
          l10n.mention,
          // This card's own context: whatever opened it may be gone by now.
          () => mentionPerson(context, ref, openRoomId!, person.displayName),
        ),
      if (isSelf)
        (
          Icons.settings_outlined,
          l10n.settings,
          () => SettingsScreen.open(host),
        ),
      (Icons.more_horiz, l10n.more, () => showPersonMenu(host, person)),
    ];

    return ContextCardSurface(
      padding: EdgeInsets.zero,
      child: Column(
        key: const Key('profile_card'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MxAvatar(
                  name: person.displayName,
                  seed: person.userId,
                  mxcUri: person.avatarMxc,
                  size: 64,
                ),
                const SizedBox(height: 8),
                _NameAndId(person: person),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: ShapeDecoration(
                        color: dot,
                        shape: const CircleBorder(),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(presenceLabel, style: context.text.subtitle),
                  ],
                ),
                if (status.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: ShapeDecoration(
                      color: colors.listItemHover,
                      shape: shapes.row(),
                    ),
                    child: EmojiText(status, style: context.text.messageBody),
                  ),
                ],
                if (chips.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final chip in chips)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: ShapeDecoration(
                            color: colors.listItemHover,
                            shape: const StadiumBorder(),
                          ),
                          child: Text(chip, style: context.text.timestamp),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Row(
              children: [
                for (final (icon, label, run) in actions)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: _ProfileButton(
                        key: Key('profile_${label.toLowerCase()}'),
                        icon: icon,
                        label: label,
                        onTap: () {
                          Navigator.of(context).pop();
                          run();
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _NameAndId extends StatelessWidget {
  const _NameAndId({required this.person, this.small = false});

  final PersonRef person;
  final bool small;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        EmojiText(
          person.displayName,
          style: small
              ? context.text.username
              : context.text.title.copyWith(fontWeight: FontWeight.w700),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        // The id in full: two people can share a name, the id is unique.
        SelectableText(
          person.userId,
          style: context.text.timestamp,
          maxLines: 1,
        ),
      ],
    );
  }
}

class _ProfileButton extends StatelessWidget {
  const _ProfileButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 52,
        decoration: ShapeDecoration(
          color: hovered ? colors.cardSelected : colors.listItemHover,
          shape: shapes.row(),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 17,
              color: hovered ? colors.textHeader : colors.textPrimary,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: context.text.timestamp.copyWith(
                color: hovered ? colors.textHeader : colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
