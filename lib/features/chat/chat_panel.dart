// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/theme_context.dart';
import '../common/measure_size.dart';
import '../shell/floating/floating_card.dart';
import '../shell/floating/side_card_button.dart';
import '../phone/phone_layout.dart';
import '../activity/activity_page.dart';
import '../home/home_view.dart';
import '../../theme/app_layout.dart';
import '../rooms/room_list_provider.dart';
import '../shell/chat_in_window_note.dart';
import '../shell/chat_window_scope.dart';
import '../shell/chat_windows.dart';
import '../shell/selection_providers.dart';
import '../spaces/space_summary.dart';
import '../spaces/widgets/space_home.dart';
import '../voice/call_controller_provider.dart';
import '../voice/call_view_provider.dart';
import '../voice/floating/call_stage.dart';
import '../voice/widgets/call_grid.dart';
import 'widgets/chat_drop_target.dart';
import 'widgets/chat_header.dart';
import 'widgets/empty_chat_view.dart';
import 'widgets/message_composer.dart';
import 'widgets/typing_indicator.dart';
import 'widgets/message_list.dart';
import 'widgets/pinned_banner.dart';

/// The right-hand column: header, messages, composer.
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
  Widget build(BuildContext context, WidgetRef ref) {
    final roomId = this.roomId ?? ref.watch(selectedRoomIdProvider);
    if (roomId == null) return const _NoRoomView();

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

    // The call takes the column, rather than sharing it with a shrunken
    // timeline. A grid of faces and screens is the thing being looked at while
    // it is up, and splitting the height between the two leaves both too small
    // to be worth having — a screen share unreadable, the conversation three
    // lines deep. `CallViewToggle` in the header is the way back.
    final controller = ref.watch(callControllerProvider);
    final timeline = ref.watch(timelinePreferredProvider);

    if (context.shapes.floating) {
      return _FloatingChat(
        roomId: roomId,
        header: header,
        onClose: onClose,
        onSwap: onSwap,
      );
    }

    // The timeline subtree is built once and captured, not built inside the
    // `ListenableBuilder`: it holds the keyed `MessageList`, and rebuilding
    // that on every LiveKit event would throw its scroll position away several
    // times a second while somebody was talking.
    final conversation = _dropTarget(
      context,
      // Covers the message list and the composer, so a file can be dropped
      // anywhere in the chat area. Deliberately excludes the header — dropping
      // on a room title means nothing — and the call grid, whose native video
      // views swallow hit tests.
      roomId: roomId,
      roomName: header.name,
      child: Column(
        children: [
          Expanded(
            // Keyed by room so switching rooms rebuilds the list state (scroll
            // position, controller) instead of reusing the old one.
            child: MessageList(
              key: ValueKey(roomId),
              roomId: roomId,
              roomName: header.name,
            ),
          ),
          TypingIndicator(roomId: roomId),
          MessageComposer(
            // Per room, like `MessageList` above. Without it the same `State`
            // — and so the same `TextEditingController` — was reused across
            // rooms, and a draft typed in one appeared in the next.
            key: ValueKey(roomId),
            roomId: roomId,
            roomName: header.name,
          ),
        ],
      ),
    );

    return Container(
      color: context.colors.timelineBackground,
      child: Column(
        children: [
          ChatHeader(header: header, onClose: onClose, onSwap: onSwap),
          PinnedBanner(roomId: roomId),
          Expanded(
            // `isInCallFor` lives on a `ChangeNotifier`, not in provider state,
            // so watching the provider would settle the answer once at build
            // and never move again — joining a call would leave the column on
            // the timeline until something unrelated rebuilt it.
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, child) =>
                  controller.isInCallFor(roomId) && !timeline
                  ? CallGrid(roomId: roomId)
                  : child!,
              child: conversation,
            ),
          ),
        ],
      ),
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
    // On a phone the cards keep clear of the notch and the home indicator,
    // and who is typing shows in the header, above the keyboard.
    final phone = isPhoneLayout(context);
    final margin = phone ? 8.0 : kCardMargin;
    final safe = phone ? MediaQuery.paddingOf(context) : EdgeInsets.zero;

    final conversation = _dropTarget(
      context,
      roomId: roomId,
      roomName: header.name,
      child: Stack(
        children: [
          Positioned.fill(
            child: MessageList(
              key: ValueKey(roomId),
              roomId: roomId,
              roomName: header.name,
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
            child: MeasureSize(
              onChange: _setComposer,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!phone) TypingIndicator(roomId: roomId),
                  MessageComposer(
                    key: ValueKey(roomId),
                    roomId: roomId,
                    roomName: header.name,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        // In the call, the stage takes the whole base plate: it has its own
        // top bar, and the chat is a button away in its control bar.
        if (controller.isInCallFor(roomId) && !timeline) {
          return CallStage(roomId: roomId);
        }
        return Stack(
          children: [
            // The background is the shell's, under the whole window.
            Positioned.fill(child: conversation),
            Positioned(
              left: margin,
              right: margin,
              top: safe.top + margin,
              child: MeasureSize(
                onChange: _setHeader,
                child: FloatingCard(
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
              ),
            ),
          ],
        );
      },
    );
  }
}

/// What fills the column when no room is open.
///
/// On Home that is the activity summary, which is the whole point of following
/// people: the moment you have nothing else to look at is the moment you want
/// to know where everyone is. Inside a space it is what the space contains —
/// the summary spans every room, so scoping it to one space would either lie
/// about what it covers or repeat itself on every rail entry, whereas "what is
/// in here" is a question only this space can answer.
class _NoRoomView extends ConsumerWidget {
  const _NoRoomView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spaceId = ref.watch(selectedSpaceIdProvider);
    final floating = ref.watch(layoutProvider.select((l) => l.isFloating));
    final view = switch (spaceId) {
      kHomeSpaceId when floating => const HomeView(),
      kHomeSpaceId => const ActivityPage(),
      // "Other rooms" is a list, not a space: there is no overview of it.
      kOtherRoomsId => const EmptyChatView(),
      _ when floating => HomeView(spaceId: spaceId),
      _ => SpaceHome(spaceId: spaceId),
    };
    if (!floating) return view;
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
