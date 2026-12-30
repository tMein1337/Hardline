// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../chat/jump_answer.dart';
import '../../chat/widgets/message_composer.dart';
import '../../chat/widgets/message_list.dart';
import '../../common/short_space.dart';
import '../../people/plain_chat.dart';
import '../../phone/phone_layout.dart';
import '../../rooms/room_list_provider.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/chat_windows.dart';
import '../../shell/floating/floating_card.dart';
import '../../shell/floating/shell_prefs.dart';
import '../../shell/selection_providers.dart';
import '../../shell/split_view.dart';
import '../../spaces/space_summary.dart';
import '../call_controller_provider.dart';
import '../call_view_prefs.dart';
import '../call_view_provider.dart';
import 'call_stage.dart';
import 'pip_card.dart';
import 'stage_layout.dart';
import '../../../l10n/l10n.dart';

/// Whether the call sits in the side card while the chat has the base plate.
class CallInSideCard extends Notifier<bool> {
  @override
  bool build() => false;

  /// Moves the call into the side card, opening it, and the chat onto the
  /// base plate.
  void move() {
    state = true;
    ref.read(timelinePreferredProvider.notifier).showTimeline();
    if (!ref.read(sideCardShownProvider)) {
      ref.read(shellPrefsProvider.notifier).setSideCard(open: true);
    }
  }

  /// Back onto the base plate.
  void back() {
    state = false;
    ref.read(timelinePreferredProvider.notifier).showCall();
  }
}

final callInSideCardProvider = NotifierProvider<CallInSideCard, bool>(
  CallInSideCard.new,
);

/// Whether the side card shows the chat next to the call on the stage.
class SideChatShown extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool shown) => state = shown;
}

final sideChatShownProvider = NotifierProvider<SideChatShown, bool>(
  SideChatShown.new,
);

/// Whether the call fills the base plate right now.
final callOnStageProvider = Provider<bool>((ref) {
  final controller = ref.watch(callControllerProvider);
  ref.watch(callStatusTickProvider);
  return controller.isInCall && !ref.watch(callOffScreenProvider);
});

/// Whether the side card has the call's chat to show: the call is on the
/// stage, and the card holds neither the call itself nor Home's overview.
final sideChatOfferedProvider = Provider<bool>((ref) {
  if (!ref.watch(callOnStageProvider)) return false;
  if (ref.watch(callInSideCardProvider)) return false;
  return ref.watch(selectedSpaceIdProvider) != kHomeSpaceId ||
      ref.watch(activeRoomIdProvider) != null;
});

/// Brings the chat of [roomId] on screen, so that something can be typed into
/// it: a call may have taken its place, or it may be in a window of its own.
///
/// A call stays where it is, with the chat beside it in the side card. Where
/// there is no side card to use (a phone, a chat window), the chat takes the
/// call's place instead. The chat is there from the next frame on.
void showChatOf(BuildContext context, WidgetRef ref, String roomId) {
  final inChatWindow = ChatWindowScope.of(context);
  final callInPlace =
      ref.read(callControllerProvider).isInCallFor(roomId) &&
      !ref.read(timelinePreferredProvider);
  if (callInPlace &&
      !inChatWindow &&
      !isPhoneLayout(context) &&
      ref.read(sideChatOfferedProvider)) {
    ref.read(sideChatShownProvider.notifier).set(true);
    if (!ref.read(sideCardShownProvider)) {
      ref.read(shellPrefsProvider.notifier).setSideCard(open: true);
    }
    return;
  }
  if (callInPlace) ref.read(timelinePreferredProvider.notifier).showTimeline();
  if (inChatWindow) return;
  // The main window only shows a note for a chat in a window of its own.
  final windows = ref.read(chatWindowsProvider.notifier);
  if (windows.entryFor(roomId) case final entry?) windows.show(entry.viewId);
}

/// The call, small, in the side card.
class SideCallView extends ConsumerWidget {
  const SideCallView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    ref.watch(callStatusTickProvider);
    final prefs = ref.watch(callViewPrefsProvider);
    final roomId = controller.roomId;
    if (roomId == null) return const SizedBox.shrink();
    final name = ref.watch(roomHeaderProvider(roomId))?.name ?? l10n.call;
    final entries = stageEntries(controller, prefs.hiddenDisplay);

    return Column(
      key: const Key('side_call'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardSectionTitle(name),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: CallTiles(
              entries: entries,
              layout: CallLayout.grid,
              focused: null,
              roomId: roomId,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('side_call_back'),
                  onPressed: ref.read(callInSideCardProvider.notifier).back,
                  icon: const Icon(Icons.open_in_full, size: 16),
                  label: Text(l10n.backCall),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                key: const Key('side_call_leave'),
                tooltip: l10n.leaveCall,
                color: context.colors.danger,
                onPressed: controller.leave,
                icon: const Icon(Icons.call_end),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The call's chat in the side card, next to the call on the stage.
class SideChatView extends ConsumerStatefulWidget {
  const SideChatView({super.key});

  @override
  ConsumerState<SideChatView> createState() => _SideChatViewState();
}

class _SideChatViewState extends ConsumerState<SideChatView> {
  final _jumpAnswers = JumpAnswerLink();

  @override
  Widget build(BuildContext context) {
    final roomId = ref.watch(callControllerProvider).roomId;
    if (roomId == null) return const SizedBox.shrink();
    final name = ref.watch(roomHeaderProvider(roomId))?.name ?? '';
    return MessagesAndComposer(
      key: const Key('side_chat'),
      messages: MessageList(
        roomId: roomId,
        roomName: name,
        // A closed side card stays built, unseen: no caret into that.
        jumpAnswers: ref.watch(sideCardShownProvider) ? _jumpAnswers : null,
        padding: const EdgeInsets.only(bottom: 8),
      ),
      composer: Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PlainChatNote(roomId: roomId),
            Flexible(
              child: MessageComposer(
                roomId: roomId,
                roomName: name,
                jumpAnswers: _jumpAnswers,
                focusOnOpen: ref.watch(sideCardShownProvider),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
