// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../activity/activity_providers.dart';
import '../../activity/widgets/following_manager.dart';
import '../../activity/widgets/message_activity_row.dart';
import '../../people/person_cards.dart';
import '../../activity/widgets/voice_activity_row.dart';
import '../../chat/threads/open_thread.dart';
import '../../chat/threads/threads_tab.dart';
import '../../chat/pinned_messages.dart';
import '../../chat/widgets/pinned_list.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../phone/phone_layout.dart';
import '../../phone/phone_sheet.dart';
import '../../rooms/room_members.dart';
import '../../rooms/widgets/room_manage_dialog.dart';
import '../../search/media_tab.dart';
import '../../spaces/space_summary.dart';
import '../selection_providers.dart';
import '../split_view.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/floating/pip_card.dart';
import '../../voice/floating/side_call.dart';
import 'first_start_tour.dart';
import 'floating_card.dart';
import 'shell_prefs.dart';
import 'user_card.dart';
import '../../../l10n/l10n.dart';

/// Width of the side card.
/// The side card's default width; it can be dragged wider or narrower.
const kSideCardWidth = kDefaultSideCardWidth;

/// The shortest the side card can be dragged with what it shows now.
double minSideCardHeight(WidgetRef ref, {required bool second}) {
  // The upper card gives its tab up to a call, or to the call's chat. All of
  // it is watched up front: the controller itself does not say when a call
  // starts or ends.
  ref.watch(callStatusTickProvider);
  final callHere = ref.watch(callInSideCardProvider);
  final chat =
      ref.watch(callOnStageProvider) && ref.watch(sideChatShownProvider);
  if (!second) {
    if (callHere && ref.watch(callControllerProvider).isInCall) {
      return kMinSideCardHeightCall;
    }
    if (chat) return kMinSideCardHeightChat;
  }
  final tab = ref.watch(
    shellPrefsProvider.select((p) => second ? p.secondTab : p.sideTab),
  );
  final roomId = ref.watch(activeRoomIdProvider);
  return switch (tab) {
    SideTab.pinned => kMinSideCardHeightPins,
    SideTab.threads
        when ref.watch(
          openThreadsProvider.select((open) => open[roomId] != null),
        ) =>
      kMinSideCardHeightChat,
    _ => kMinSideCardHeight,
  };
}

/// The card on the right: one tab at a time, chosen in its own tab row.
///
/// [second] is the card below it in Information-rich, which shows the other
/// tab. A tab is never in both: picking the one the other card shows swaps
/// them.
class SideCard extends ConsumerWidget {
  const SideCard({
    super.key,
    this.second = false,
    this.onClose,
    this.inSheet = false,
  });

  final bool second;

  /// The phone layout's sheet: as wide as the screen, on the sheet's own
  /// surface, and with the room's settings a tap away.
  final bool inSheet;

  /// Shown as a close button on the top card.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(shellPrefsProvider);
    // The sheet opens on the members, from its Members button, and keeps
    // its tab to itself: the side card on a wider window is not changed.
    final tab = inSheet
        ? ref.watch(_sheetTabProvider)
        : second
        ? prefs.secondTab
        : prefs.sideTab;
    final width = inSheet ? double.infinity : prefs.sideCardWidth;
    Widget card({required Key key, required Widget child}) => inSheet
        ? KeyedSubtree(key: key, child: child)
        : FloatingCard(key: key, child: child);

    // The call moved here from the stage.
    final callHere =
        !second &&
        ref.watch(callInSideCardProvider) &&
        ref.watch(callControllerProvider).isInCall;
    if (callHere) {
      return FloatingCard(
        key: const Key('side_card'),
        inCall: true,
        child: SizedBox(width: width, child: const SideCallView()),
      );
    }
    // The call on the stage: its chat can sit here.
    final offersChat = !second && ref.watch(callOnStageProvider);
    final chat = offersChat && ref.watch(sideChatShownProvider);

    // Home's overview has no room for the tabs to be about: the people you
    // follow instead.
    final onHome =
        ref.watch(selectedSpaceIdProvider) == kHomeSpaceId &&
        ref.watch(selectedRoomIdProvider) == null;
    if (onHome && !second) {
      return FloatingCard(
        key: const Key('side_card'),
        child: SizedBox(
          width: width,
          child: _FollowingPanel(onClose: onClose),
        ),
      );
    }

    // The pins tab names how many there are, like the header's pin button.
    final pinRoom = ref.watch(activeRoomIdProvider);
    final pinCount = pinRoom == null
        ? 0
        : ref.watch(pinnedMessagesProvider(pinRoom)).ids.length;
    String labelOf(SideTab t) => t == SideTab.pinned && pinCount > 0
        ? '${t.label} · $pinCount'
        : t.label;

    final roomId = ref.watch(selectedRoomIdProvider);
    // Another chat opened from the sheet, from the activity or a member:
    // the sheet was about the one before, and covers the new one.
    if (inSheet) {
      ref.listen(selectedRoomIdProvider, (previous, next) {
        if (next != previous) _closeSheet(context);
      });
    }
    return card(
      key: Key(second ? 'side_card_second' : 'side_card'),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: _tourTarget(
                      second: second,
                      child: _TabStrip(
                        children: [
                          if (offersChat)
                            _TabButton(
                              key: const Key('side_tab_1_chat'),
                              icon: Icons.chat_bubble_outline,
                              label: l10n.chat,
                              selected: chat,
                              onTap: () => ref
                                  .read(sideChatShownProvider.notifier)
                                  .set(true),
                            ),
                          for (final t in SideTab.shown)
                            _TabButton(
                              key: Key('side_tab_${second ? 2 : 1}_${t.name}'),
                              icon: t.icon,
                              label: labelOf(t),
                              selected: t == tab && !chat,
                              onTap: () {
                                if (!second) {
                                  ref
                                      .read(sideChatShownProvider.notifier)
                                      .set(false);
                                }
                                if (inSheet) {
                                  ref.read(_sheetTabProvider.notifier).show(t);
                                } else {
                                  ref
                                      .read(shellPrefsProvider.notifier)
                                      .showTab(t, second: second);
                                }
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (inSheet && roomId != null) ...[
                    const SizedBox(width: 4),
                    CardIconButton(
                      key: const Key('side_card_room_settings'),
                      icon: Icons.settings_outlined,
                      tooltip: l10n.roomSettings,
                      size: 40,
                      onTap: () => RoomManageDialog.show(context, roomId),
                    ),
                  ],
                  if (onClose case final close?) ...[
                    const SizedBox(width: 4),
                    CardIconButton(
                      icon: Icons.close,
                      tooltip: l10n.closeSideCard,
                      size: 26,
                      onTap: close,
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: chat
                  ? const SideChatView()
                  : switch (tab) {
                      SideTab.members => const RoomMembersList(),
                      SideTab.media => const MediaTab(),
                      SideTab.threads => const _ThreadsTab(),
                      SideTab.pinned => const _PinnedTab(),
                      SideTab.activity => const _ActivityTab(),
                    },
            ),
          ],
        ),
      ),
    );
  }
}

/// The tab of the phone layout's sheet, for as long as it is open.
class _SheetTab extends Notifier<SideTab> {
  @override
  SideTab build() => SideTab.members;

  void show(SideTab tab) => state = tab;
}

final _sheetTabProvider = NotifierProvider.autoDispose<_SheetTab, SideTab>(
  _SheetTab.new,
);

/// The icon of each side card tab.
extension on SideTab {
  IconData get icon => switch (this) {
    SideTab.members => Icons.people_outline,
    SideTab.media => Icons.image_outlined,
    SideTab.threads => Icons.forum_outlined,
    SideTab.pinned => Icons.push_pin_outlined,
    SideTab.activity => Icons.show_chart,
  };
}

/// The first card's tabs are what the tour shows for the side card.
Widget _tourTarget({required bool second, required Widget child}) =>
    second ? child : TourTarget(step: TourStep.sideCard, child: child);

/// The side card's tabs on one shared strip, always all of them in view.
///
/// The open tab takes the most room and shows its name; the others shrink to
/// their icon and name themselves in a tooltip.
class _TabStrip extends StatelessWidget {
  const _TabStrip({required this.children});

  final List<_TabButton> children;

  /// How much wider than a closed tab the open one is.
  static const _openFlex = 24;
  static const _closedFlex = 10;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        // Half the divider: a quiet track that follows the theme.
        color: context.colors.divider.withValues(alpha: 0.5),
        shape: context.shapes.rounded(10),
      ),
      child: Row(
        children: [
          for (final (i, tab) in children.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            Expanded(flex: tab.selected ? _openFlex : _closedFlex, child: tab),
          ],
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: AppTooltip(
        message: label,
        child: Hoverable(
          onTap: onTap,
          builder: (context, hovered) {
            final color = selected || hovered
                ? colors.textHeader
                : colors.textMuted;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: isPhoneLayout(context) ? kPhoneTouchTarget : 28,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: selected
                    ? colors.cardSelected
                    : hovered
                    ? colors.listItemHover
                    : null,
                shape: shapes.rounded(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: color),
                  if (selected) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                        style: context.text.timestamp.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Who is in [roomId], or in the open room: the side card's members tab,
/// and the members card of a chat window.
class RoomMembersList extends ConsumerStatefulWidget {
  const RoomMembersList({super.key, this.roomId});

  final String? roomId;

  @override
  ConsumerState<RoomMembersList> createState() => _RoomMembersListState();
}

class _RoomMembersListState extends ConsumerState<RoomMembersList> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final roomId = widget.roomId ?? ref.watch(activeRoomIdProvider);
    if (roomId == null) {
      return _TabHint(l10n.openRoomSeeWho);
    }
    // Asks the homeserver for everyone once; until it answers, the people
    // already known are shown.
    ref.watch(roomMembersLoadProvider(roomId));
    final all = ref.watch(roomMembersProvider(roomId));
    final list = all.matching(_search.text);

    final rows = <Widget>[];
    for (final standing in MemberStanding.values) {
      final members = list.standing(standing);
      if (members.isEmpty) continue;
      rows.add(CardSectionTitle('${standing.heading} · ${members.length}'));
      for (final member in members) {
        rows.add(_MemberRow(member: member, roomId: roomId));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
          child: TextField(
            key: const Key('side_members_search'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: context.text.subtitle,
            decoration: InputDecoration(
              isDense: true,
              hintText: l10n.findSomeone,
              prefixIcon: Icon(Icons.search, size: 16),
            ),
          ),
        ),
        Expanded(
          child: rows.isEmpty
              ? _TabHint(l10n.nobodyMatches)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                  children: rows,
                ),
        ),
      ],
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({required this.member, required this.roomId});

  final RoomMember member;
  final String roomId;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final person = PersonRef(
      userId: member.userId,
      displayName: member.name,
      avatarMxc: member.avatarMxc,
    );

    return Hoverable(
      key: Key('side_member_${member.userId}'),
      onTap: () => showProfileCard(context, person),
      onSecondaryTap: () => showPersonMenu(context, person),
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: ShapeDecoration(
          color: hovered ? colors.listItemHover : null,
          shape: shapes.row(),
        ),
        child: Row(
          children: [
            MxAvatar(
              name: member.name,
              seed: member.userId,
              mxcUri: member.avatarMxc,
              size: 26,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                member.name,
                style: context.text.channelNameActive,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (member.level > 0)
              Text(member.role, style: context.text.timestamp),
          ],
        ),
      ),
    );
  }
}

/// The open room's threads.
class _ThreadsTab extends ConsumerWidget {
  const _ThreadsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roomId = ref.watch(activeRoomIdProvider);
    if (roomId == null) {
      return _TabHint(l10n.openRoomSeeThreads);
    }
    return ThreadsTab(key: ValueKey(roomId), roomId: roomId);
  }
}

/// The open room's pinned messages.
class _PinnedTab extends ConsumerWidget {
  const _PinnedTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roomId = ref.watch(activeRoomIdProvider);
    if (roomId == null) {
      return _TabHint(l10n.openRoomSeePins);
    }
    return PinnedMessagesList(
      key: ValueKey(roomId),
      roomId: roomId,
      // In the phone's sheet the chat is under it: the sheet goes, so the
      // message jumped to can be seen.
      onJump: PhoneSheetScope.inSheet(context)
          ? () => _closeSheet(context)
          : null,
    );
  }
}

/// Closes the phone sheet [context] is in: that sheet, not whatever is open
/// over it.
void _closeSheet(BuildContext context) {
  if (!PhoneSheetScope.inSheet(context)) return;
  final route = ModalRoute.of(context);
  if (route != null && route.isActive) {
    Navigator.of(context).removeRoute(route);
  }
}

/// What the people you follow are doing.
class _ActivityTab extends ConsumerWidget {
  const _ActivityTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voice = ref.watch(followedVoiceActivityProvider).items;
    final messages = ref.watch(followedMessagesProvider).items;
    if (voice.isEmpty && messages.isEmpty) {
      // Scrolls where the card is dragged too short for it.
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _TabHint(l10n.followPeopleSeeHere),
              SizedBox(height: 8),
              AddPeopleButton(),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
      children: [
        if (voice.isNotEmpty) ...[
          CardSectionTitle(l10n.calls2),
          for (final entry in voice) VoiceActivityRow(activity: entry),
        ],
        if (messages.isNotEmpty) ...[
          CardSectionTitle(l10n.messages),
          for (final entry in messages) MessageActivityRow(activity: entry),
        ],
      ],
    );
  }
}

/// Who you follow and where they are, for Home.
class _FollowingPanel extends ConsumerWidget {
  const _FollowingPanel({this.onClose});

  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final people = ref.watch(followingProvider).items;
    final inCalls = {
      for (final entry in ref.watch(followedVoiceActivityProvider).items)
        entry.userId: entry,
    };

    return Column(
      key: const Key('side_following'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
          child: Row(
            children: [
              Expanded(child: CardSectionTitle(l10n.following)),
              if (onClose case final close?)
                CardIconButton(
                  icon: Icons.close,
                  tooltip: l10n.closeSideCard,
                  size: 26,
                  onTap: close,
                ),
            ],
          ),
        ),
        Expanded(
          child: people.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    child: _TabHint(l10n.followPeopleSeeHereWhere),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                  children: [
                    for (final person in people)
                      Builder(
                        builder: (anchor) {
                          final call = inCalls[person.userId];
                          return Hoverable(
                            key: Key('following_${person.userId}'),
                            onTap: () => showProfileCard(
                              anchor,
                              PersonRef(
                                userId: person.userId,
                                displayName: person.displayName,
                              ),
                            ),
                            onSecondaryTap: () => showPersonMenu(
                              anchor,
                              PersonRef(
                                userId: person.userId,
                                displayName: person.displayName,
                              ),
                            ),
                            builder: (context, hovered) => AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              decoration: ShapeDecoration(
                                color: hovered ? colors.listItemHover : null,
                                shape: context.shapes.row(),
                              ),
                              child: Row(
                                children: [
                                  MxAvatar(
                                    name: person.displayName,
                                    seed: person.userId,
                                    mxcUri: person.avatarMxc,
                                    size: 28,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          person.displayName,
                                          style: context.text.username.copyWith(
                                            fontSize: context.text.sized(13),
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        Text(
                                          call == null
                                              ? person.userId
                                              : l10n.roomname(call.roomName),
                                          style: context.text.timestamp
                                              .copyWith(
                                                color: call == null
                                                    ? null
                                                    : colors.voiceConnected,
                                              ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: AddPeopleButton(),
          ),
        ),
      ],
    );
  }
}

class _TabHint extends StatelessWidget {
  const _TabHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: context.text.subtitle,
    ),
  );
}
