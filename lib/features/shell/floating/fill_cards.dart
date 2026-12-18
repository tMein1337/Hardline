// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Room;

import '../../../core/matrix/room_buckets.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../core/util/display_name.dart';
import '../../../core/util/snapshot_list.dart';
import '../../../theme/theme_context.dart';
import '../../activity/activity_navigation.dart';
import '../../activity/activity_providers.dart';
import '../../activity/widgets/message_activity_row.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../rooms/room_list_item.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/matrix_rtc_membership.dart';
import '../../voice/voice_expiry_tick_provider.dart';
import '../../voice/voice_participants_provider.dart';
import 'floating_card.dart';
import 'shell_prefs.dart';
import '../../../l10n/l10n.dart';
import '../../voice/calls_available.dart';

/// Most calls "Live now" lists.
const kLiveNowMax = 2;

/// Most entries "For you" lists.
const kForYouMax = 3;

/// Rooms with a call running right now, busiest first.
final liveCallRoomsProvider = Provider<ListSnapshot<RoomListItem>>((ref) {
  ref.watch(matrixTickProvider);
  ref.watch(voiceExpiryTickProvider);
  final client = ref.watch(clientProvider);

  final live = <(Room, int)>[
    for (final room in joinedRoomsById(client).values)
      if (liveMembershipsOf(room).map((m) => m.userId).toSet().length
          case final n when n > 0)
        (room, n),
  ]..sort((a, b) => b.$2.compareTo(a.$2));

  return ListSnapshot([for (final (room, _) in live) RoomListItem.from(room)]);
});

/// Whether "Live now" has anything to show, which is whether it is drawn.
final liveNowVisibleProvider = Provider<bool>(
  (ref) =>
      ref.watch(shellPrefsProvider.select((p) => p.showLiveNow)) &&
      ref.watch(liveCallRoomsProvider).isNotEmpty,
);

/// Whether "For you" has anything to show.
final forYouVisibleProvider = Provider<bool>(
  (ref) =>
      ref.watch(shellPrefsProvider.select((p) => p.showForYou)) &&
      ref.watch(followedMessagesProvider).isNotEmpty,
);

/// Calls running in your rooms, with a way in.
///
/// Empty means no card at all, not an empty card.
class LiveNowCard extends ConsumerWidget {
  const LiveNowCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rooms = ref.watch(liveCallRoomsProvider).items.take(kLiveNowMax);
    return _FillCard(
      key: const Key('fill_live_now'),
      title: l10n.liveNow,
      onHide: () => ref
          .read(shellPrefsProvider.notifier)
          .update((p) => p.copyWith(showLiveNow: false)),
      children: [for (final room in rooms) _LiveRow(room: room)],
    );
  }
}

class _LiveRow extends ConsumerWidget {
  const _LiveRow({required this.room});

  final RoomListItem room;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final people = ref.watch(voiceParticipantsProvider(room.id)).items;
    final names = people.take(3).map((p) => displaySafeName(p.displayName));
    final more = people.length - names.length;
    final controller = ref.watch(callControllerProvider);

    return Hoverable(
      onTap: () => openRoom(ref, room.id),
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: ShapeDecoration(
          color: hovered ? colors.listItemHover : null,
          shape: shapes.row(),
        ),
        child: Row(
          children: [
            Icon(Icons.graphic_eq, size: 18, color: colors.voiceConnected),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    room.name,
                    style: context.text.username.copyWith(
                      fontSize: context.text.sized(13),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    [names.join(', '), if (more > 0) '+$more'].join(' '),
                    style: context.text.timestamp,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (callsAvailable)
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) => controller.isInCallFor(room.id)
                    ? const SizedBox.shrink()
                    : _JoinPill(
                        onTap: () => joinFromActivity(
                          context,
                          ref,
                          room.id,
                          room.voiceJoinability,
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

class _JoinPill extends StatelessWidget {
  const _JoinPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedScale(
        scale: hovered ? 1.05 : 1,
        duration: const Duration(milliseconds: 140),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: colors.voiceConnected,
            shape: const StadiumBorder(),
          ),
          child: Text(
            l10n.join,
            style: context.text.timestamp.copyWith(
              color: colors.textOnAccent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Recent messages from people you follow.
class ForYouCard extends ConsumerWidget {
  const ForYouCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(followedMessagesProvider).items.take(kForYouMax);
    return _FillCard(
      key: const Key('fill_for_you'),
      title: l10n.forYou,
      onHide: () => ref
          .read(shellPrefsProvider.notifier)
          .update((p) => p.copyWith(showForYou: false)),
      children: [
        for (final entry in entries) MessageActivityRow(activity: entry),
      ],
    );
  }
}

/// A card under the room card. Shows a hide button while hovered; hidden
/// cards come back in Settings › Appearance › Layout.
class _FillCard extends StatefulWidget {
  const _FillCard({
    super.key,
    required this.title,
    required this.onHide,
    required this.children,
  });

  final String title;
  final VoidCallback onHide;
  final List<Widget> children;

  @override
  State<_FillCard> createState() => _FillCardState();
}

class _FillCardState extends State<_FillCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: FloatingCard(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CardSectionTitle(
              widget.title,
              trailing: AnimatedOpacity(
                opacity: _hovered ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: AppTooltip(
                  message: l10n.hideCardSettingsAppearance,
                  child: Hoverable(
                    onTap: widget.onHide,
                    builder: (context, hovered) => Icon(
                      Icons.visibility_off_outlined,
                      size: 16,
                      color: hovered ? colors.textHeader : colors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
            ...widget.children,
          ],
        ),
      ),
    );
  }
}
