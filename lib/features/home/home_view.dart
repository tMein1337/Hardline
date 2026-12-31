// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/matrix_tick_provider.dart';
import '../../core/matrix/hardline_client.dart';
import '../people/encryption_down.dart';
import '../people/starting_chats.dart';
import '../../core/matrix/group_chats.dart';
import '../phone/phone_layout.dart';
import '../phone/still_backdrop.dart';
import 'package:matrix/matrix.dart' show Room;

import '../../core/providers/injected_providers.dart';
import '../accounts/account_entry.dart' show localpartOf;
import '../../core/providers/own_profile_provider.dart';
import '../../core/util/display_name.dart';
import '../../core/util/time_format.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../activity/activity_entries.dart' show MessageActivity;
import '../activity/activity_providers.dart';
import '../activity/widgets/message_activity_row.dart';
import '../chat/emoji_data.dart';
import '../chat/emoji_shortcodes.dart';
import '../chat/widgets/emoji_picker.dart' show skinToneProvider;
import '../common/context_card.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../common/unread_badge.dart';
import '../notifications/push_routes.dart';
import '../rooms/invites_provider.dart';
import '../rooms/join_requests.dart';
import '../../core/matrix/room_capabilities.dart' show canInvite;
import '../rooms/room_list_item.dart';
import '../rooms/widgets/invite_card.dart';
import '../rooms/widgets/join_request_list.dart';
import '../search/search_card.dart' show JoinPill;
import '../shell/floating/dock_entries_provider.dart';
import '../shell/floating/fill_cards.dart' show liveCallRoomsProvider;
import '../shell/floating/floating_card.dart';
import '../shell/split_view.dart';
import '../spaces/space_hierarchy_provider.dart';
import '../spaces/space_summary.dart';
import '../spaces/widgets/space_picture.dart';
import '../spaces/widgets/invite_people_dialog.dart';
import '../spaces/widgets/space_home.dart'
    show SpaceRoomsList, spaceContentsSummary;
import '../voice/call_controller_provider.dart';
import '../voice/voice_participants_provider.dart';
import '../voice/widgets/stream_badges.dart';
import 'for_you.dart';
import 'home_prefs.dart';
import '../../l10n/l10n.dart';
import '../common/notice.dart';
import '../common/emoji_text.dart';

/// Widest the cards get, however wide the window.
const kHomeMaxWidth = 720.0;

/// Most entries a list card shows.
const kHomeListMax = 5;

/// One group of the "Unread" card: a dock entry with unread rooms.
class UnreadGroup {
  const UnreadGroup({required this.entry, required this.rooms});

  final SpaceSummary entry;
  final List<RoomListItem> rooms;

  /// Unread messages; zero when its rooms are only marked unread by hand.
  int get count => rooms.fold(0, (n, r) => n + r.notificationCount);

  int get unreadTotal => rooms.fold(0, (n, r) => n + r.unreadTotal);

  /// The room a click opens: one with new messages, which the number is
  /// about, before one only marked unread.
  RoomListItem get target => rooms.firstWhere(
    (r) => r.notificationCount > 0 || r.hasMention,
    orElse: () => rooms.first,
  );
}

/// Unread rooms, grouped the way the dock groups them.
final homeUnreadProvider = Provider<List<UnreadGroup>>((ref) {
  return [
    for (final entry in ref.watch(dockEntriesProvider).items)
      if ([
            for (final room
                in ref.watch(floatingRoomListProvider(entry.id)).items)
              if (room.hasUnread || room.hasMention) room,
          ]
          case final rooms when rooms.isNotEmpty)
        UnreadGroup(entry: entry, rooms: rooms),
  ];
});

/// The rooms a space's overview is about: those its room card lists.
/// Null on Home, which is about everything.
Set<String>? _scope(WidgetRef ref, String? spaceId) => spaceId == null
    ? null
    : {
        for (final room in ref.watch(floatingRoomListProvider(spaceId)).items)
          room.id,
      };

bool _within(Set<String>? scope, String roomId) =>
    scope == null || scope.contains(roomId);

/// The layout a Home or a space overview keeps its cards in.
NotifierProvider<HomeLayoutPrefs, HomeLayout> _layoutOf(String? spaceId) =>
    spaceId == null ? homeLayoutProvider : spaceLayoutProvider;

/// Home in the floating layouts: a greeting and a column of cards.
///
/// With [spaceId], the overview of that space: the same cards, about only
/// what is in it, and its rooms with Join.
///
/// Which cards show and in which order is the user's: Customize lets them
/// drag a card by its top, hide it, or add it back.
class HomeView extends ConsumerStatefulWidget {
  const HomeView({super.key, this.spaceId});

  /// The space this is the overview of; null for Home.
  final String? spaceId;

  @override
  ConsumerState<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends ConsumerState<HomeView> {
  bool _editing = false;
  HomeCard? _flash;
  final _keys = {for (final card in HomeCard.values) card: GlobalKey()};

  void _goTo(HomeCard card) {
    final target = _keys[card]?.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
    setState(() => _flash = card);
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (mounted && _flash == card) setState(() => _flash = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final spaceId = widget.spaceId;
    final provider = _layoutOf(spaceId);
    final layout = ref.watch(provider);
    // On a phone the sides are narrower, and the end of the list stays clear
    // of the tab bar laid over it.
    final phone = isPhoneLayout(context);
    // There Live now is the first thing on Home while a call runs, and
    // nothing at all while none does. Not while editing: the card has to be
    // there to be moved or hidden.
    final noCalls =
        phone && !_editing && _liveIn(ref, _scope(ref, spaceId)).isEmpty;
    // Nor requests to join while nobody asks, anywhere.
    final requests = _requestsIn(ref, _scope(ref, spaceId), spaceId);
    final noRequests = !_editing && requests.isEmpty;
    final opened = ref.watch(openedJoinRequestProvider);
    final visible = [
      // Hidden, but a click on a notification led here.
      if (!_editing &&
          layout.hidden.contains(HomeCard.requests) &&
          requests.any((request) => request.roomId == opened))
        HomeCard.requests,
      for (final card in layout.visible)
        if (!(noCalls && card == HomeCard.live) &&
            !(noRequests && card == HomeCard.requests))
          card,
    ];
    final listPadding = phone
        ? EdgeInsets.fromLTRB(
            12,
            8,
            12,
            24 + MediaQuery.paddingOf(context).bottom,
          )
        : const EdgeInsets.fromLTRB(24, 8, 24, 24);

    Widget card(HomeCard which, int index) => Padding(
      key: ValueKey(which),
      padding: const EdgeInsets.only(bottom: 16),
      child: _HomeCardFrame(
        key: _keys[which],
        card: which,
        spaceId: spaceId,
        index: index,
        editing: _editing,
        flash: _flash == which,
      ),
    );

    final list = _editing
        ? ReorderableListView(
            key: const Key('home_cards_reorder'),
            buildDefaultDragHandles: false,
            padding: listPadding,
            onReorderItem: (from, to) =>
                ref.read(provider.notifier).move(from, to),
            footer: _AddCardButton(spaceId: spaceId, hidden: layout.hidden),
            children: [
              for (final (i, which) in visible.indexed) card(which, i),
            ],
          )
        : SingleChildScrollView(
            key: const Key('home_cards'),
            padding: listPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, which) in visible.indexed) card(which, i),
                if (visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      l10n.noCardsCustomizeAdds,
                      textAlign: TextAlign.center,
                      style: context.text.subtitle,
                    ),
                  ),
              ],
            ),
          );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kHomeMaxWidth + 48),
        child: Column(
          key: Key(spaceId == null ? 'home_view' : 'space_overview'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Greeting(
              spaceId: spaceId,
              editing: _editing,
              canReset: !ref.read(provider.notifier).isStandard,
              onEdit: () => setState(() => _editing = !_editing),
              onReset: () => ref.read(provider.notifier).reset(),
            ),
            if (_editing)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(l10n.dragCardTopMove, style: context.text.subtitle),
              )
            else
              _Chips(spaceId: spaceId, cards: visible, onTap: _goTo),
            Expanded(child: list),
          ],
        ),
      ),
    );
  }
}

class _Greeting extends ConsumerWidget {
  const _Greeting({
    required this.spaceId,
    required this.editing,
    required this.canReset,
    required this.onEdit,
    required this.onReset,
  });

  final String? spaceId;
  final bool editing;
  final bool canReset;
  final VoidCallback onEdit;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pills = [
      if (editing && canReset) ...[
        _PillButton(
          key: const Key('home_reset'),
          label: l10n.reset,
          onTap: onReset,
        ),
        const SizedBox(width: 8),
      ],
      _PillButton(
        key: const Key('home_customize'),
        label: editing ? l10n.done : l10n.customize,
        strong: editing,
        onTap: onEdit,
      ),
    ];
    if (spaceId case final spaceId?) {
      return _SpaceHead(spaceId: spaceId, editing: editing, pills: pills);
    }

    final userId = ref.watch(ownUserIdProvider);
    final name =
        ref.watch(ownProfileProvider).value?.displayName ?? localpartOf(userId);
    final first = name.trim().split(RegExp(r'\s+')).first;

    return Padding(
      padding: isPhoneLayout(context)
          ? const EdgeInsets.fromLTRB(16, 20, 12, 8)
          : const EdgeInsets.fromLTRB(24, 72, 24, 12),
      child: Row(
        children: [
          Expanded(
            child: EmojiText(
              '${greetingFor(DateTime.now())}, $first',
              style: context.text.title.copyWith(
                fontSize: context.text.sized(24),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ...pills,
        ],
      ),
    );
  }
}

/// A space's overview opens with the space: its picture, name, what is in
/// it, and Invite where the server would take one.
class _SpaceHead extends ConsumerWidget {
  const _SpaceHead({
    required this.spaceId,
    required this.editing,
    required this.pills,
  });

  final String spaceId;
  final bool editing;
  final List<Widget> pills;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref
        .watch(dockEntriesProvider)
        .items
        .where((e) => e.id == spaceId)
        .firstOrNull;
    final name = entry?.name ?? l10n.space;
    ref.watch(roomsLoadedAnewProvider);
    final space = roomToShow(ref.watch(clientProvider), spaceId);
    final contents = ref.watch(spaceHierarchyProvider(spaceId)).value;
    // From the room summary; before sync has sent one, whoever is loaded.
    final members =
        space?.summary.mJoinedMemberCount ?? space?.getParticipants().length;
    final facts = [
      if (contents != null && contents.children.isNotEmpty)
        spaceContentsSummary(contents.children, truncated: contents.truncated),
      if (members != null && members > 0)
        '$members ${members == 1 ? 'member' : 'members'}',
    ];
    final topic = space?.topic ?? '';

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 72, 24, 12),
      child: Row(
        children: [
          MxAvatar(
            name: name,
            seed: spaceId,
            mxcUri: entry?.avatarMxc,
            size: 44,
            borderRadius: BorderRadius.circular(12),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EmojiText(
                  name,
                  key: const Key('space_overview_name'),
                  style: context.text.title.copyWith(
                    fontSize: context.text.sized(24),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (facts.isNotEmpty || topic.isNotEmpty)
                  EmojiText(
                    [...facts, if (topic.isNotEmpty) topic].join(' · '),
                    style: context.text.timestamp,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (!editing && space != null && canInvite(space)) ...[
            _PillButton(
              key: const Key('space_invite'),
              label: l10n.invite,
              onTap: () => InvitePeopleDialog.show(
                context,
                roomId: spaceId,
                roomName: name,
                isSpace: true,
              ),
            ),
            const SizedBox(width: 8),
          ],
          ...pills,
        ],
      ),
    );
  }
}

/// "Good morning" until noon, "Good afternoon" until six, then evening.
String greetingFor(DateTime now) => switch (now.hour) {
  >= 5 && < 12 => l10n.goodMorning,
  >= 12 && < 18 => l10n.goodAfternoon,
  _ => l10n.goodEvening,
};

class _PillButton extends StatelessWidget {
  const _PillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.strong = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: ShapeDecoration(
          color: strong
              ? colors.textLink.withValues(alpha: hovered ? 0.3 : 0.2)
              : (hovered ? colors.listItemHover : colors.cardSurface),
          shape: StadiumBorder(side: BorderSide(color: colors.cardBorder)),
        ),
        child: Text(
          label,
          style: context.text.username.copyWith(
            fontSize: context.text.sized(13),
            color: strong ? colors.textLink : colors.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// A count per shown card; a click scrolls to it.
///
/// Fixed above the cards, so it stays while they scroll.
class _Chips extends ConsumerWidget {
  const _Chips({
    required this.spaceId,
    required this.cards,
    required this.onTap,
  });

  final String? spaceId;
  final List<HomeCard> cards;
  final void Function(HomeCard) onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final scope = _scope(ref, spaceId);
    final calls = _liveIn(ref, scope).length;
    final forYou = _forYouIn(ref, scope).where((e) => !e.$2).length;
    final invites = ref.watch(roomInvitesProvider).items.length;
    final following = _followingIn(ref, scope).length;
    final unread = _unreadIn(ref, spaceId);
    final rooms = spaceId == null
        ? 0
        : ref.watch(spaceHierarchyProvider(spaceId!)).value?.children.length ??
              0;

    final requests = _requestsIn(ref, scope, spaceId).length;

    (String, Color?) chip(HomeCard card) => switch (card) {
      HomeCard.requests => (
        l10n.requestsToJoinCount(requests),
        colors.textHeader,
      ),
      HomeCard.live => (
        calls == 0 ? l10n.noCalls : l10n.callsRunning(calls),
        calls == 0 ? null : colors.voiceConnected,
      ),
      HomeCard.forYou => (
        forYou == 0 ? l10n.allCaughtUp : l10n.foryou(forYou),
        forYou == 0 ? null : colors.unreadBadge,
      ),
      HomeCard.invites => (
        invites == 0
            ? l10n.noInvites
            : '$invites ${invites == 1 ? 'invite' : 'invites'}',
        invites == 0 ? null : colors.textLink,
      ),
      HomeCard.following => (
        l10n.followingPeopleFollow(following),
        following == 0 ? null : colors.textHeader,
      ),
      HomeCard.unread => (
        unread == 0 ? l10n.nothingUnread : '$unread unread',
        unread == 0 ? null : colors.unreadBadge,
      ),
      HomeCard.rooms => ('$rooms ${rooms == 1 ? 'room' : 'rooms'}', null),
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final card in cards)
            if (chip(card) case (final label, final dot))
              Hoverable(
                key: Key('home_chip_${card.name}'),
                onTap: () => onTap(card),
                builder: (context, hovered) => AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: ShapeDecoration(
                    color: hovered ? colors.listItemHover : colors.cardSurface,
                    shape: StadiumBorder(
                      side: BorderSide(color: colors.cardBorder),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dot ?? colors.textMuted,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: context.text.timestamp.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// A card with its head: title, count, action, and in Customize the
/// drag handle and the eye.
class _HomeCardFrame extends ConsumerWidget {
  const _HomeCardFrame({
    super.key,
    required this.card,
    required this.spaceId,
    required this.index,
    required this.editing,
    required this.flash,
  });

  final HomeCard card;
  final String? spaceId;
  final int index;
  final bool editing;
  final bool flash;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final scope = _scope(ref, spaceId);
    final forYou = _forYouIn(ref, scope).where((e) => !e.$2).length;

    final (int count, Widget? action) = switch (card) {
      HomeCard.requests => (_requestsIn(ref, scope, spaceId).length, null),
      HomeCard.live => (_liveIn(ref, scope).length, null),
      HomeCard.forYou => (
        forYou,
        forYou == 0
            ? null
            : _TextAction(
                key: const Key('home_mark_all_read'),
                label: l10n.markAllRead,
                onTap: () {
                  final log = ref.read(forYouProvider.notifier);
                  scope == null ? log.markAllRead() : log.markAllReadIn(scope);
                },
              ),
      ),
      HomeCard.invites => (ref.watch(roomInvitesProvider).items.length, null),
      HomeCard.following => (0, null),
      HomeCard.unread => (0, null),
      HomeCard.rooms => (0, null),
    };

    Widget head = Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
      child: Row(
        children: [
          if (editing) ...[
            Icon(Icons.drag_indicator, size: 18, color: colors.textMuted),
            const SizedBox(width: 6),
          ],
          Text(
            card.title.toUpperCase(),
            style: context.text.timestamp.copyWith(
              fontSize: context.text.sized(11.5),
              fontWeight: FontWeight.w600,
              letterSpacing: 0.7,
              color: colors.textMuted,
            ),
          ),
          if (count > 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: colors.textHeader.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                '$count',
                style: context.text.timestamp.copyWith(
                  fontSize: context.text.sized(11),
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ],
          const Spacer(),
          ?action,
          if (editing)
            Hoverable(
              key: Key('home_hide_${card.name}'),
              onTap: () => ref.read(_layoutOf(spaceId).notifier).hide(card),
              builder: (context, hovered) => Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.visibility_off_outlined,
                  size: 17,
                  color: hovered ? colors.textHeader : colors.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
    if (editing) {
      head = MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: ReorderableDragStartListener(index: index, child: head),
      );
    }

    return AnimatedContainer(
      key: Key('home_card_${card.name}'),
      duration: const Duration(milliseconds: 200),
      decoration: ShapeDecoration(
        shape: context.shapes.rounded(
          context.shapes.cardRadius,
          BorderSide(
            color: flash || editing
                ? colors.textLink.withValues(alpha: flash ? 0.8 : 0.35)
                : Colors.transparent,
          ),
        ),
      ),
      child: FloatingCard(
        // On a phone only the background is behind it, except for a card being
        // dragged over the others.
        plainBehind:
            !editing &&
            isPhoneLayout(context) &&
            ref.watch(plainBackdropProvider),
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            head,
            switch (card) {
              HomeCard.requests => switch (_requestsIn(ref, scope, spaceId)) {
                [] => _Empty(l10n.nobodyAsking),
                final requests => JoinRequestList(
                  requests: requests,
                  spaceId: spaceId,
                ),
              },
              HomeCard.live => _LiveBody(spaceId: spaceId),
              HomeCard.forYou => _ForYouBody(spaceId: spaceId),
              HomeCard.invites => const _InvitesBody(),
              HomeCard.following => _FollowingBody(spaceId: spaceId),
              HomeCard.unread =>
                spaceId == null
                    ? const _UnreadBody()
                    : _SpaceUnreadBody(spaceId: spaceId!),
              HomeCard.rooms => SpaceRoomsList(spaceId: spaceId!),
            },
          ],
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label,
          style: context.text.timestamp.copyWith(
            color: hovered ? colors.textHeader : colors.textMuted,
            decoration: hovered ? TextDecoration.underline : null,
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
    child: Text(text, style: context.text.subtitle),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onSecondaryTap,
    this.below,
    this.selected = false,
  });

  final Widget leading;
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Right-click, or holding the row down on a phone.
  final VoidCallback? onSecondaryTap;

  /// Under the subtitle, in the same column: the buttons of an opened row.
  final Widget? below;

  /// Opened: tinted like a hovered row, so it reads as one with [below].
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      onSecondaryTap: onSecondaryTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        margin: const EdgeInsets.symmetric(horizontal: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: ShapeDecoration(
          color: selected || (hovered && onTap != null)
              ? colors.listItemHover
              : null,
          shape: context.shapes.row(),
        ),
        child: Row(
          crossAxisAlignment: below == null
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            leading,
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DefaultTextStyle.merge(
                    style: context.text.username.copyWith(
                      fontSize: context.text.sized(13),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    child: title,
                  ),
                  if (subtitle case final sub?)
                    DefaultTextStyle.merge(
                      style: context.text.timestamp,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      child: sub,
                    ),
                  ?below,
                ],
              ),
            ),
            if (trailing case final t?) ...[const SizedBox(width: 10), t],
          ],
        ),
      ),
    );
  }
}

/// Calls running in [scope], or everywhere.
List<RoomListItem> _liveIn(WidgetRef ref, Set<String>? scope) => [
  for (final room in ref.watch(liveCallRoomsProvider).items)
    if (_within(scope, room.id)) room,
];

/// Requests to join [spaceId], a space inside it or a room in [scope], or
/// anything.
List<JoinRequest> _requestsIn(
  WidgetRef ref,
  Set<String>? scope,
  String? spaceId,
) {
  final requests = ref.watch(joinRequestsProvider).items;
  if (spaceId == null || requests.isEmpty) return requests;
  final ofSpace = requestsForSpace(ref.watch(clientProvider), spaceId);
  return [
    for (final request in requests)
      if (ofSpace(request) || _within(scope, request.roomId)) request,
  ];
}

/// What is for you from [scope], each with whether it was read.
List<(ForYouEntry, bool)> _forYouIn(WidgetRef ref, Set<String>? scope) {
  final state = ref.watch(forYouProvider);
  return [
    for (final entry in state.entries)
      if (_within(scope, entry.roomId)) (entry, state.isRead(entry)),
  ];
}

/// Messages from people you follow, from [scope].
List<MessageActivity> _followingIn(WidgetRef ref, Set<String>? scope) => [
  for (final message in ref.watch(followedMessagesProvider).items)
    if (_within(scope, message.roomId)) message,
];

/// Unread messages in [spaceId]'s rooms, or everywhere. A room only marked
/// unread by hand counts as one.
int _unreadIn(WidgetRef ref, String? spaceId) => spaceId == null
    ? ref.watch(homeUnreadProvider).fold(0, (n, g) => n + g.unreadTotal)
    : ref
          .watch(floatingRoomListProvider(spaceId))
          .items
          .fold(0, (n, r) => n + r.unreadTotal);

class _LiveBody extends ConsumerWidget {
  const _LiveBody({required this.spaceId});

  final String? spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rooms = _liveIn(ref, _scope(ref, spaceId));
    if (rooms.isEmpty) return _Empty(l10n.noCallsRightNow);
    return Column(
      children: [
        for (final room in rooms.take(kHomeListMax)) _LiveRow(room: room),
      ],
    );
  }
}

class _LiveRow extends ConsumerWidget {
  const _LiveRow({required this.room});

  final RoomListItem room;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final people = ref.watch(voiceParticipantsProvider(room.id)).items;
    final names = people.take(3).map((p) => displaySafeName(p.displayName));
    final more = people.length - names.length;
    final controller = ref.watch(callControllerProvider);
    final phone = isPhoneLayout(context);

    return _Row(
      key: Key('home_live_${room.id}'),
      onTap: () => openRoom(ref, room.id),
      leading: Icon(Icons.graphic_eq, size: 20, color: colors.voiceConnected),
      title: EmojiText(room.name),
      subtitle: Row(
        children: [
          Flexible(
            child: EmojiText(
              [names.join(', '), if (more > 0) '+$more'].join(' '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (people.where((p) => p.isLive || p.hasCamera).firstOrNull
              case final streaming?) ...[
            const SizedBox(width: 6),
            StreamBadges(participant: streaming),
          ],
        ],
      ),
      trailing: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => controller.isInCallFor(room.id)
            // A phone goes back into its call; leaving is done there.
            ? phone
                  ? JoinPill(
                      key: Key('home_live_open_${room.id}'),
                      label: l10n.open,
                      height: kPhoneTouchTarget,
                      onTap: () => openCall(ref, room.id),
                    )
                  : JoinPill(label: l10n.leave, onTap: controller.leave)
            : JoinPill(
                key: Key('home_live_join_${room.id}'),
                height: phone ? kPhoneTouchTarget : 26,
                label: l10n.join,
                onTap: () => joinFromActivity(
                  context,
                  ref,
                  room.id,
                  room.voiceJoinability,
                ),
              ),
      ),
    );
  }
}

class _ForYouBody extends ConsumerWidget {
  const _ForYouBody({required this.spaceId});

  final String? spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // What was read has been dealt with: it leaves the list rather than
    // staying behind greyed out.
    final entries = [
      for (final e in _forYouIn(ref, _scope(ref, spaceId)))
        if (!e.$2) e,
    ];
    if (entries.isEmpty) {
      return _Empty(l10n.allCaughtUp2);
    }
    return Column(
      children: [
        for (final (entry, read) in entries.take(kHomeListMax))
          // Keyed by the entry: a row's state (opened, a reply being typed)
          // must not pass to another entry when one above leaves or arrives.
          _ForYouRow(key: ValueKey(entry.eventId), entry: entry, read: read),
      ],
    );
  }
}

class _ForYouRow extends ConsumerStatefulWidget {
  const _ForYouRow({super.key, required this.entry, required this.read});

  final ForYouEntry entry;
  final bool read;

  @override
  ConsumerState<_ForYouRow> createState() => _ForYouRowState();
}

/// A click opens the message in its room. A right-click (holding the row on
/// a phone) offers the rest: "Reply directly" answers in place, under the
/// row, without leaving Home. Read once answered or visited, because a read
/// entry leaves the list.
class _ForYouRowState extends ConsumerState<_ForYouRow> {
  bool _replying = false;
  bool _menuOpen = false;
  bool _sending = false;
  final _reply = EmojiEditingController();
  final _replyFocus = FocusNode();
  late final _shortcodes = EmojiShortcodeFormatter(
    controller: _reply,
    decorate: (emoji) => withSkinTone(emoji, ref.read(skinToneProvider)),
  );

  ForYouEntry get _entry => widget.entry;

  @override
  void dispose() {
    _reply.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  void _visit() {
    ref.read(forYouProvider.notifier).markRead(_entry);
    if (_entry.kind == ForYouKind.reaction) {
      openRoom(ref, _entry.roomId);
    } else {
      jumpToMessage(ref, _entry.roomId, _entry.eventId);
    }
  }

  void _startReply() {
    setState(() => _replying = true);
    // After the frame: the field is built by then, and the closed menu has
    // handed focus back to the page, which would otherwise take it again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _replying) _replyFocus.requestFocus();
    });
  }

  Future<void> _showMenu({required bool canReply, Room? room}) async {
    setState(() => _menuOpen = true);
    // The card only names the choice; it runs once the card is gone, and
    // only if the row is still there: a receipt from another device can take
    // the entry off the list while the card is open.
    VoidCallback? chosen;
    await showContextCard<void>(
      context,
      builder: (_) => ContextMenuCard(
        actions: [
          if (canReply)
            CardAction(
              key: Key('home_for_you_reply_${_entry.eventId}'),
              icon: Icons.reply_rounded,
              label: l10n.replyDirectly,
              onTap: () => chosen = _startReply,
            ),
          CardAction(
            key: Key('home_for_you_open_${_entry.eventId}'),
            icon: Icons.tag,
            label: room == null ? l10n.open : l10n.openInRoom(_roomName(room)),
            onTap: () => chosen = _visit,
          ),
          kContextDivider,
          CardAction(
            key: Key('home_for_you_read_${_entry.eventId}'),
            icon: Icons.check_rounded,
            label: l10n.markRead,
            onTap: () =>
                chosen = () =>
                    ref.read(forYouProvider.notifier).markRead(_entry),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _menuOpen = false);
    chosen?.call();
  }

  Future<void> _send() async {
    if (_sending || _reply.text.trim().isEmpty) return;
    if (isEncryptionDown(context, _entry.roomId)) return;
    setState(() => _sending = true);
    final client = ref.read(clientProvider);
    final notifier = ref.read(forYouProvider.notifier);
    final notices = Notices.maybeOf(context);
    final providers = ref.container;
    final me = client.userID;
    final roomId = _entry.roomId;
    final sent = await replyFromHome(
      client,
      _entry,
      _shortcodes.finish(_reply.text),
      // Nobody is to write in a chat still being made.
      // Which another account does not know of.
      isHeldBack: () =>
          client.userID != me ||
          !identical(providers.read(clientProvider), client) ||
          providers.read(heldBackRoomsProvider).contains(roomId),
    );
    if (!mounted) return;
    if (sent) {
      // Answered: it has been dealt with, and leaves the list.
      notifier.markRead(_entry);
    } else {
      setState(() => _sending = false);
      notices?.failed(l10n.couldNotSendReply);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    final read = widget.read;
    final colors = context.colors;
    final client = ref.watch(clientProvider);
    final room = client.getRoomById(entry.roomId);
    final user = room?.unsafeGetUserFromMemoryOrFallback(entry.senderId);
    final name = displaySafeName(
      user?.calcDisplayname() ?? localpartOf(entry.senderId),
    );
    // A reaction is on a message of yours: nothing of theirs to answer.
    final canReply = entry.kind != ForYouKind.reaction && room != null;

    return _Row(
      key: Key('home_for_you_${entry.eventId}'),
      selected: _replying || _menuOpen,
      // While a reply is being typed, a click on the row closes the field
      // rather than leaving Home and losing the draft; on a phone, with no
      // Escape key, it is the way to close it.
      onTap: _replying
          // A no-op while sending rather than null: without any callback the
          // row drops its gesture detector, rebuilds the field and loses
          // focus, so a failed send could not be retried with Enter.
          ? (_sending ? () {} : () => setState(() => _replying = false))
          : _visit,
      onSecondaryTap: _replying
          ? null
          : () => _showMenu(canReply: canReply, room: room),
      leading: MxAvatar(
        name: name,
        seed: entry.senderId,
        mxcUri: user?.avatarUrl?.toString(),
        size: 32,
      ),
      title: Text.rich(
        TextSpan(
          children: [
            ...emojiSpans(name),
            ...emojiSpans(
              ' ${entry.what}${room == null ? '' : ' in ${_roomName(room)}'}',
              style: context.text.timestamp,
            ),
          ],
        ),
      ),
      subtitle: EmojiText(
        entry.text,
        style: TextStyle(color: read ? colors.textMuted : colors.textPrimary),
      ),
      below: !_replying
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  UnsavedInput(
                    // As a phone's tabs do.
                    staysUnderChat:
                        isPhoneLayout(context) &&
                        (ModalRoute.isFirstOf(context) ?? false),
                    unsaved: () => _reply.text.trim().isNotEmpty,
                    child: _replyField(context, name),
                  ),
                  // A phone has neither Enter nor Escape to point at.
                  if (!isPhoneLayout(context)) ...[
                    const SizedBox(height: 4),
                    Text(
                      l10n.enterSendsEscCloses,
                      style: context.text.timestamp,
                    ),
                  ],
                ],
              ),
            ),
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(formatRelativeTime(entry.time), style: context.text.timestamp),
          const SizedBox(height: 4),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: read ? Colors.transparent : colors.unreadBadge,
            ),
          ),
        ],
      ),
    );
  }

  Widget _replyField(BuildContext context, String name) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            setState(() => _replying = false),
      },
      child: TextField(
        key: Key('home_for_you_reply_field_${_entry.eventId}'),
        controller: _reply,
        focusNode: _replyFocus,
        inputFormatters: [_shortcodes],
        enabled: !_sending,
        style: context.text.inputText,
        textInputAction: TextInputAction.send,
        onSubmitted: (_) => _send(),
        decoration: InputDecoration(
          isDense: true,
          hintText: l10n.replyToName(name),
          suffixIcon: IconButton(
            key: Key('home_for_you_send_${_entry.eventId}'),
            tooltip: l10n.send,
            iconSize: 16,
            onPressed: _sending ? null : _send,
            icon: const Icon(Icons.send_rounded),
          ),
        ),
      ),
    );
  }
}

String _roomName(Room room) => room.shownName();

class _InvitesBody extends ConsumerWidget {
  const _InvitesBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invites = ref.watch(roomInvitesProvider).items;
    if (invites.isEmpty) return _Empty(l10n.noOpenInvites);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          for (final invite in invites)
            InviteCard(key: ValueKey(invite.roomId), invite: invite),
        ],
      ),
    );
  }
}

class _FollowingBody extends ConsumerWidget {
  const _FollowingBody({required this.spaceId});

  final String? spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = _followingIn(ref, _scope(ref, spaceId));
    if (messages.isEmpty) {
      return _Empty(l10n.nothingNewPeopleFollow);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          for (final message in messages.take(kHomeListMax))
            MessageActivityRow(activity: message),
        ],
      ),
    );
  }
}

class _UnreadBody extends ConsumerWidget {
  const _UnreadBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final groups = ref.watch(homeUnreadProvider);
    if (groups.isEmpty) return _Empty(l10n.nothingUnread2);
    return Column(
      children: [
        for (final group in groups)
          _Row(
            key: Key('home_unread_${group.entry.id}'),
            onTap: () {
              ref
                  .read(splitViewProvider.notifier)
                  .open(spaceId: group.entry.id, roomId: group.target.id);
            },
            leading: group.entry.isHome
                ? SizedBox(
                    width: 32,
                    height: 32,
                    child: Icon(
                      Icons.chat_bubble_outline,
                      size: 18,
                      color: colors.textMuted,
                    ),
                  )
                : SpacePicture(space: group.entry, size: 32),
            title: EmojiText(
              group.entry.isHome ? l10n.directMessages : group.entry.name,
            ),
            subtitle: EmojiText(
              group.rooms.map((r) => r.name).join(', '),
              maxLines: 1,
            ),
            trailing: _UnreadMark(
              count: group.count,
              marked: group.rooms.any((r) => r.markedUnread),
            ),
          ),
      ],
    );
  }
}

/// The number of unread messages, or the dot of a room only marked unread.
class _UnreadMark extends StatelessWidget {
  const _UnreadMark({required this.count, required this.marked});

  final int count;
  final bool marked;

  @override
  Widget build(BuildContext context) => count == 0 && marked
      ? const Padding(
          // Centred under the badges of the other rows.
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: MarkedUnreadDot(),
        )
      : UnreadBadge(count: count);
}

/// A space's unread rooms, each on its own row.
class _SpaceUnreadBody extends ConsumerWidget {
  const _SpaceUnreadBody({required this.spaceId});

  final String spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rooms = [
      for (final room in ref.watch(floatingRoomListProvider(spaceId)).items)
        if (room.hasUnread || room.hasMention) room,
    ];
    if (rooms.isEmpty) return _Empty(l10n.nothingUnread2);
    return Column(
      children: [
        for (final room in rooms)
          _Row(
            key: Key('home_unread_${room.id}'),
            onTap: () => ref
                .read(splitViewProvider.notifier)
                .openFromList(spaceId: spaceId, roomId: room.id),
            leading: MxAvatar(
              name: room.name,
              seed: room.id,
              mxcUri: room.avatarMxc,
              size: 32,
            ),
            title: EmojiText(room.name),
            trailing: _UnreadMark(
              count: room.notificationCount,
              marked: room.markedUnread,
            ),
          ),
      ],
    );
  }
}

/// "+ Add card" under the cards in Customize: every card, the hidden ones
/// with Add.
class _AddCardButton extends ConsumerWidget {
  const _AddCardButton({required this.spaceId, required this.hidden});

  final String? spaceId;
  final Set<HomeCard> hidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    return Builder(
      builder: (anchor) => Hoverable(
        key: const Key('home_add_card'),
        onTap: () => showContextCard<void>(
          anchor,
          width: 300,
          builder: (menu) => ContextCardSurface(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardSectionTitle(l10n.cards),
                for (final card in ref.read(_layoutOf(spaceId).notifier).all)
                  _GalleryRow(
                    card: card,
                    space: spaceId != null,
                    added: !hidden.contains(card),
                    onAdd: () {
                      ref.read(_layoutOf(spaceId).notifier).add(card);
                      Navigator.of(menu).pop();
                    },
                  ),
              ],
            ),
          ),
        ),
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: ShapeDecoration(
            color: hovered ? colors.listItemHover : null,
            shape: context.shapes.rounded(
              context.shapes.cardRadius,
              BorderSide(color: colors.cardBorder),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add, size: 18, color: colors.textPrimary),
              const SizedBox(width: 6),
              Text(
                l10n.addCard,
                style: context.text.username.copyWith(
                  fontSize: context.text.sized(13),
                ),
              ),
              if (hidden.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  l10n.hiddencountHidden(hidden.length),
                  style: context.text.timestamp,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GalleryRow extends StatelessWidget {
  const _GalleryRow({
    required this.card,
    required this.space,
    required this.added,
    required this.onAdd,
  });

  final HomeCard card;
  final bool space;
  final bool added;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Icon(card.icon, size: 18, color: colors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  card.title,
                  style: context.text.username.copyWith(
                    fontSize: context.text.sized(13),
                  ),
                ),
                Text(
                  card.describe(space: space),
                  style: context.text.timestamp,
                ),
              ],
            ),
          ),
          if (added)
            Text(l10n.added, style: context.text.timestamp)
          else
            JoinPill(
              key: Key('home_gallery_add_${card.name}'),
              label: l10n.add,
              onTap: onAdd,
            ),
        ],
      ),
    );
  }
}
