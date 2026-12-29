// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../people/starting_chats.dart';
import '../rooms/widgets/room_avatar.dart';
import '../../core/matrix/space_children.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/util/display_name.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../theme/theme_context.dart';
import '../chat/chat_panel.dart';
import '../chat/pinned_messages.dart';
import '../chat/widgets/pinned_banner.dart';
import '../chat/widgets/transfer_progress.dart';
import '../chat/typing_provider.dart';
import '../chat/widgets/chat_more_menu.dart';
import '../rooms/room_list_provider.dart';
import '../search/search_card.dart';
import '../search/search_query.dart';
import '../shell/floating/side_card.dart';
import '../shell/selection_providers.dart';
import '../voice/call_controller_provider.dart';
import '../voice/join_voice_action.dart';
import '../voice/voice_joinability.dart';
import '../voice/voice_participants_provider.dart';
import '../../l10n/l10n.dart';
import 'phone_layout.dart';
import 'phone_sheet.dart';
import '../common/emoji_text.dart';

/// How far in from the left edge a swipe starts that goes back.
const kBackSwipeEdge = 24.0;

/// Leaves the open chat for the list it came from.
void closePhoneChat(WidgetRef ref) {
  final spaceId = ref.read(selectedSpaceIdProvider);
  ref.read(selectedRoomIdsProvider.notifier).clear(spaceId);
}

/// A chat on a phone: the whole screen, over the tabs. Back in the header
/// leaves it, and so does a swipe from the left edge.
class PhoneChatPage extends ConsumerStatefulWidget {
  const PhoneChatPage({super.key, required this.roomId});

  /// Fixed, not read from the selection: a page sliding away after Back
  /// keeps showing the chat that was left.
  final String roomId;

  @override
  ConsumerState<PhoneChatPage> createState() => _PhoneChatPageState();
}

class _PhoneChatPageState extends ConsumerState<PhoneChatPage> {
  double _dx = 0;
  bool _dragging = false;

  void _end(double width, double velocity) {
    final back = _dx > width / 3 || velocity > 700;
    setState(() {
      _dragging = false;
      _dx = back ? width : 0;
    });
    if (back) closePhoneChat(ref);
  }

  @override
  Widget build(BuildContext context) {
    final gone =
        ref.watch(roomHeaderProvider(widget.roomId)) == null &&
        ref.watch(startingChatProvider(widget.roomId)) == null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Stack(
          children: [
            AnimatedContainer(
              duration: _dragging
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(_dx, 0, 0),
              child: gone
                  // A room that was left, or cannot be read any more, has no
                  // header and so no Back of its own.
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: 56,
                          child: _HeaderButton(
                            key: const Key('phone_chat_back'),
                            icon: Icons.arrow_back_ios_new,
                            label: l10n.back,
                            onTap: () => closePhoneChat(ref),
                          ),
                        ),
                        Expanded(child: ChatPanel(roomId: widget.roomId)),
                      ],
                    )
                  : ChatPanel(roomId: widget.roomId),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: kBackSwipeEdge,
              child: GestureDetector(
                key: const Key('phone_chat_back_edge'),
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (_) => setState(() => _dragging = true),
                onHorizontalDragUpdate: (details) => setState(
                  () => _dx = (_dx + details.delta.dx).clamp(0.0, width),
                ),
                onHorizontalDragEnd: (details) =>
                    _end(width, details.primaryVelocity ?? 0),
                onHorizontalDragCancel: () => _end(width, 0),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The chat's header on a phone: back, who or what the chat is, and the
/// few things wanted from the top of a chat. Who is typing shows here,
/// where the keyboard cannot cover it.
class PhoneChatHeader extends ConsumerWidget {
  const PhoneChatHeader({super.key, required this.header});

  final RoomHeader header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final typing = typingSentence(ref.watch(typingUsersProvider(header.id)));
    final about = typing ?? _about(ref);
    final pinsButton = !ref.watch(pinnedMessagesProvider(header.id)).isEmpty;

    return SizedBox(
      height: 56,
      child: Row(
        children: [
          _HeaderButton(
            key: const Key('phone_chat_back'),
            icon: Icons.arrow_back_ios_new,
            label: l10n.back,
            onTap: () => closePhoneChat(ref),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (header.isGroup) ...[
                      RoomAvatar(
                        name: header.name,
                        seed: header.id,
                        mxcUri: header.avatarMxc,
                        faces: header.faces,
                        size: 22,
                      ),
                      const SizedBox(width: 6),
                    ] else if (!header.isDirect) ...[
                      Icon(Icons.tag, size: 16, color: colors.textFaint),
                      const SizedBox(width: 2),
                    ],
                    Flexible(
                      child: EmojiText(
                        header.name,
                        style: context.text.title.copyWith(
                          fontSize: context.text.sized(15),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (header.isEncrypted) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.lock, size: 12, color: colors.success),
                    ],
                  ],
                ),
                if (about != null)
                  EmojiText(
                    about,
                    key: Key(
                      typing == null ? 'phone_chat_about' : 'phone_chat_typing',
                    ),
                    style: context.text.timestamp.copyWith(
                      color: typing == null ? null : colors.accent,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          // Running uploads and downloads, and all the pins: as on the
          // desktop.
          SizedBox(
            height: kPhoneTouchTarget,
            child: Center(child: const TransfersButton()),
          ),
          _StartCallButton(header: header),
          if (pinsButton)
            _HeaderButton(
              key: const Key('chat_header_pins'),
              icon: Icons.push_pin_outlined,
              label: l10n.pinnedMessages,
              onTap: () => showPinnedMessages(context, header.id),
            ),
          _HeaderButton(
            key: const Key('phone_chat_search'),
            icon: Icons.search,
            label: l10n.search,
            onTap: () => showSearchCard(context, ref, scope: SearchScope.room),
          ),
          _HeaderButton(
            key: const Key('phone_chat_members'),
            icon: Icons.group_outlined,
            label: l10n.members,
            onTap: () => showPhoneSheet<void>(
              context,
              tall: true,
              builder: (_) => const SideCard(inSheet: true),
            ),
          ),
          SizedBox.square(
            dimension: kPhoneTouchTarget,
            child: ChatMoreButton(roomId: header.id),
          ),
        ],
      ),
    );
  }

  /// "Hardline Dev · 5 members": where the room is filed and how many are
  /// in it. A direct chat says neither: the name already is the person.
  String? _about(WidgetRef ref) {
    if (header.groupMembers case final count?) return l10n.memberCount(count);
    if (header.isDirect) return null;
    ref.watch(matrixTickProvider);
    final client = ref.watch(clientProvider);
    final room = client.getRoomById(header.id);
    if (room == null) return null;
    final count =
        room.summary.mJoinedMemberCount ?? room.getParticipants().length;
    final spaceId = spaceIdOfRoom(client, header.id);
    final space = spaceId == null ? null : client.getRoomById(spaceId);
    return [
      if (space != null) displaySafeName(space.getLocalizedDisplayname()),
      l10n.memberCount(count),
    ].join(' · ');
  }
}

/// Starts a call where none runs and one may be started. A running call is
/// joined from the strip under the header instead.
class _StartCallButton extends ConsumerWidget {
  const _StartCallButton({required this.header});

  final RoomHeader header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    final live = ref.watch(voiceParticipantsProvider(header.id)).isNotEmpty;
    final joinability = header.voiceJoinability;
    final canStart =
        joinability == VoiceJoinability.joinable ||
        joinability == VoiceJoinability.needsEnabling;
    if (!canStart || live) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.isInCallFor(header.id)) return const SizedBox.shrink();
        return _HeaderButton(
          key: const Key('phone_chat_start_call'),
          icon: Icons.call_outlined,
          label: l10n.startCall,
          onTap: () => joinVoiceCall(context, header.id, joinability),
        );
      },
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({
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
    return IconButton(
      onPressed: onTap,
      tooltip: label,
      iconSize: 20,
      color: context.colors.textMuted,
      constraints: const BoxConstraints.tightFor(
        width: kPhoneTouchTarget,
        height: kPhoneTouchTarget,
      ),
      padding: EdgeInsets.zero,
      icon: Icon(icon),
    );
  }
}
