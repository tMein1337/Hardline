// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../people/plain_chat.dart';
import '../people/starting_chat_view.dart';
import '../people/starting_chats.dart';
import '../common/measure_size.dart';
import '../common/notice.dart';
import '../shell/floating/floating_card.dart';
import '../shell/floating/side_card_button.dart';
import '../phone/phone_call.dart';
import '../phone/phone_layout.dart';
import '../home/home_view.dart';
import '../rooms/room_list_provider.dart';
import '../shell/chat_in_window_note.dart';
import '../shell/chat_window_scope.dart';
import '../shell/chat_windows.dart';
import '../shell/selection_providers.dart';
import '../spaces/space_summary.dart';
import '../voice/call_controller_provider.dart';
import '../voice/call_view_provider.dart';
import '../voice/floating/call_stage.dart';
import 'jump_answer.dart';
import 'widgets/chat_drop_target.dart';
import 'widgets/chat_header.dart';
import 'widgets/empty_chat_view.dart';
import 'widgets/message_composer.dart';
import 'widgets/typing_indicator.dart';
import 'widgets/message_list.dart';
import 'widgets/pinned_banner.dart';

/// The conversation: header, messages, composer.
///
/// Shows the room selected in the room list, or, as the second of two chats
/// side by side (`split_view.dart`), the fixed [roomId] with a way to close it.
class ChatPanel extends ConsumerWidget {
  const ChatPanel({super.key, this.roomId, this.onClose, this.onSwap});

  /// The room of the second pane. Null: the one selected in the room list.
  final String? roomId;

  /// Closes the pane; shown in its header.
  final VoidCallback? onClose;

  /// Trades places with the other pane; shown in its header.
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      NoticeArea(child: _content(context, ref));

  Widget _content(BuildContext context, WidgetRef ref) {
    final roomId = this.roomId ?? ref.watch(selectedRoomIdProvider);
    if (roomId == null) return const _NoRoomView();

    // A direct chat that is still being made shows that.
    if (ref.watch(startingChatProvider(roomId)) case final starting?) {
      return StartingChatView(chat: starting, onClose: onClose, onSwap: onSwap);
    }

    // A room *is* selected; we just cannot read it yet — it was left, or the
    // sync that would describe it has not arrived. Deliberately not
    // `_NoRoomView`, which would answer a question nobody asked: inside a
    // space that draws the space's contents, which is a strange thing to be
    // shown by clicking a room.
    final header = ref.watch(roomHeaderProvider(roomId));
    if (header == null) return const EmptyChatView();

    // In a window of its own: here only a note that says so. Not inside that
    // window itself, which draws this same panel.
    if (!ChatWindowScope.of(context)) {
      final windowed = ref.watch(
        chatWindowsProvider.select(
          (entries) => entries.where((e) => e.roomId == roomId).firstOrNull,
        ),
      );
      if (windowed != null) {
        return ChatInWindowNote(entry: windowed, onClose: onClose);
      }
    }

    return _FloatingChat(
      roomId: roomId,
      header: header,
      onClose: onClose,
      onSwap: onSwap,
    );
  }
}

/// Files dropped on the chat go into the composer; not in a chat window,
/// though, where the drop plugin cannot tell where in the window a drop
/// lands (it only looks at the main window).
Widget _dropTarget(
  BuildContext context, {
  required String roomId,
  required String roomName,
  required Widget child,
}) {
  if (ChatWindowScope.of(context)) return child;
  return ChatDropTarget(roomId: roomId, roomName: roomName, child: child);
}

/// The chat in the floating layouts: the messages are the base plate and run
/// the full height, with the header and the composer as cards over them.
///
/// The list leaves room at both ends for exactly what the cards take up, so the
/// newest message sits just above the composer and the oldest can scroll out
/// under the header — behind the blur, rather than being cut off at an edge.
class _FloatingChat extends ConsumerStatefulWidget {
  const _FloatingChat({
    required this.roomId,
    required this.header,
    this.onClose,
    this.onSwap,
  });

  final String roomId;
  final RoomHeader header;
  final VoidCallback? onClose;
  final VoidCallback? onSwap;

  @override
  ConsumerState<_FloatingChat> createState() => _FloatingChatState();
}

class _FloatingChatState extends ConsumerState<_FloatingChat> {
  final _jumpAnswers = JumpAnswerLink();
  double _headerHeight = 56;
  double _composerHeight = 72;

  void _setHeader(Size size) {
    if (size.height != _headerHeight) {
      setState(() => _headerHeight = size.height);
    }
  }

  void _setComposer(Size size) {
    if (size.height != _composerHeight) {
      setState(() => _composerHeight = size.height);
    }
  }

  @override
  Widget build(BuildContext context) {
    final roomId = widget.roomId;
    final header = widget.header;
    final controller = ref.watch(callControllerProvider);
    final timeline = ref.watch(timelinePreferredProvider);
    final starting = ref.read(startingChatsProvider.notifier);
    // On a phone the cards keep clear of the notch and the home indicator,
    // and who is typing shows in the header, above the keyboard.
    final phone = isPhoneLayout(context);
    final margin = phone ? 8.0 : kCardMargin;
    final safe = phone ? MediaQuery.paddingOf(context) : EdgeInsets.zero;

    final conversation = _dropTarget(
      context,
      roomId: roomId,
      roomName: header.name,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            Positioned.fill(
              child: MessageList(
                key: ValueKey(roomId),
                roomId: roomId,
                roomName: header.name,
                jumpAnswers: _jumpAnswers,
                padding: EdgeInsets.only(
                  top: safe.top + _headerHeight + 2 * margin,
                  bottom: safe.bottom + _composerHeight + margin + 8,
                ),
              ),
            ),
            Positioned(
              left: margin,
              right: margin,
              bottom: safe.bottom + margin,
              child: ConstrainedBox(
                // Up to the header, so that the list of suggestions stays in
                // sight. A very low window has no room for that.
                constraints: BoxConstraints(
                  maxHeight: math.max(
                    160,
                    constraints.maxHeight -
                        (safe.top + _headerHeight + 2 * margin) -
                        (safe.bottom + margin),
                  ),
                ),
                child: MeasureSize(
                  onChange: _setComposer,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!phone) TypingIndicator(roomId: roomId),
                      Flexible(
                        child: PlainChatNote(
                          roomId: roomId,
                          composer: MessageComposer(
                            key: ValueKey(roomId),
                            roomId: roomId,
                            roomName: header.name,
                            jumpAnswers: _jumpAnswers,
                            // Somebody was typing here while it was being made.
                            autofocus: starting.takesFocus(roomId),
                            cursor: starting.cursorIn(roomId),
                            onAutofocus: () => starting.focusTaken(roomId),
                            focusOnOpen: true,
                            // Not in a chat window: the tour's card is in the main
                            // window, and the ring would show there without it.
                            tourTarget: !ChatWindowScope.of(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final chat = Stack(
      children: [
        // The background is the shell's, under the whole window.
        Positioned.fill(child: conversation),
        Positioned(
          left: margin,
          right: margin,
          top: safe.top + margin,
          child: MeasureSize(
            onChange: _setHeader,
            child: NoticeAnchor(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FloatingCard(
                    key: const Key('chat_header_card'),
                    // The pins ride in the header's card, so the list below
                    // makes room for them through the same measurement.
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ChatHeader(
                          header: header,
                          onClose: widget.onClose,
                          onSwap: widget.onSwap,
                        ),
                        PinnedBanner(roomId: roomId),
                      ],
                    ),
                  ),
                  // A running call, under the header on a phone: there is no
                  // room list beside the chat to show it.
                  if (phone) PhoneCallStrip(roomId: roomId),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        // In the call, the stage takes the whole base plate: it has its own
        // top bar, and the chat is a button away in its control bar. On a
        // phone it is the whole screen, sliding up from below.
        final onStage = controller.isInCallFor(roomId) && !timeline;
        if (!phone) {
          if (onStage) {
            return CallStage(
              roomId: roomId,
              onClose: widget.onClose,
              onSwap: widget.onSwap,
            );
          }
          return chat;
        }
        final still = MediaQuery.disableAnimationsOf(context);
        return AnimatedSwitcher(
          duration: still ? Duration.zero : const Duration(milliseconds: 220),
          reverseDuration: still
              ? Duration.zero
              : const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) =>
              child.key == const ValueKey('phone_call_layer')
              ? SlideTransition(
                  position: Tween(
                    begin: const Offset(0, 1),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                )
              : child,
          child: onStage
              ? KeyedSubtree(
                  key: const ValueKey('phone_call_layer'),
                  child: PhoneCallStage(roomId: roomId),
                )
              : KeyedSubtree(
                  key: const ValueKey('phone_chat_layer'),
                  child: chat,
                ),
        );
      },
    );
  }
}

/// What fills the base plate when no room is open: the Home view, of
/// everything or of the selected space.
class _NoRoomView extends ConsumerWidget {
  const _NoRoomView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spaceId = ref.watch(selectedSpaceIdProvider);
    final view = switch (spaceId) {
      kHomeSpaceId => const HomeView(),
      // "Other rooms" is a list, not a space: there is no overview of it.
      kOtherRoomsId => const EmptyChatView(),
      _ => HomeView(spaceId: spaceId),
    };
    // No header here, so the side card's button sits on its own where the
    // header would have it.
    return Stack(
      children: [
        Positioned.fill(child: view),
        const Positioned(
          top: kCardMargin + 6,
          right: kCardMargin + 6,
          child: SideCardButton(key: Key('overview_side_card')),
        ),
      ],
    );
  }
}
