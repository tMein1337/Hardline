// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../rooms/widgets/room_avatar.dart';
import '../../common/app_tooltip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../phone/phone_chat.dart';
import '../../phone/phone_layout.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/chat_windows.dart';
import '../../shell/floating/shell_prefs.dart';
import '../../shell/floating/side_card_button.dart';
import '../../shell/split_view.dart';
import '../../rooms/room_list_provider.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/join_voice_action.dart';
import '../../voice/voice_joinability.dart';
import '../../voice/voice_participants_provider.dart';
import 'chat_more_menu.dart';
import 'transfer_progress.dart';
import 'pinned_banner.dart';
import '../pinned_messages.dart';
import '../../voice/floating/pip_card.dart';
import '../../voice/floating/side_call.dart';
import '../../../l10n/l10n.dart';

/// Narrower than this inside, as in a slim pane of two chats, the header saves
/// room for the name: smaller buttons, no @ or #, and no button that opens a
/// window, which the room's menu still does.
const _kRoomyHeader = 380.0;

/// Title bar of the chat column: room name, topic when there is one, the way
/// to the member list, and — in a room whose call we have joined — the switch
/// between the call and the conversation.
class ChatHeader extends ConsumerWidget {
  const ChatHeader({
    super.key,
    required this.header,
    this.onClose,
    this.onSwap,
  });

  final RoomHeader header;

  /// Set on the second of two chats side by side: closes it.
  final VoidCallback? onClose;

  /// Set on the second of two chats side by side: trades places with the
  /// first.
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isPhoneLayout(context)) return PhoneChatHeader(header: header);
    final colors = context.colors;
    final viewId = ChatWindowScope.viewIdOf(context);
    final inWindow = viewId != null;
    // The pins are a button away whenever there are any: the strip under the
    // header shows one at a time, the button all of them (in the floating
    // layouts as the side card's "Pinned" tab).
    final pinCount = ref.watch(pinnedMessagesProvider(header.id)).ids.length;
    ref.watch(callInSideCardProvider);
    ref.watch(callStatusTickProvider);
    ref.watch(activeRoomIdProvider);
    final pinsInSideCard = pinsGoToSideCard(context, ref.read, header.id);
    final pinsButton = pinCount > 0;
    final pinsTabOpen =
        pinsInSideCard &&
        ref.watch(sideCardShownProvider) &&
        !(ref.watch(callOnStageProvider) && ref.watch(sideChatShownProvider)) &&
        ref.watch(shellPrefsProvider.select((p) => p.sideTab)) ==
            SideTab.pinned;

    // Here rather than below: they watch providers, which is for a build and
    // not for a layout.
    final windowButtons = inWindow
        ? _chatWindowButtons(context, ref, viewId)
        : const <Widget>[];
    final openWindow = inWindow ? const <Widget>[] : _openWindowButton(ref);

    return Container(
      height: context.metrics.headerHeight + 8,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      // On a floating card: the card is the surface.
      child: LayoutBuilder(
        builder: (context, box) {
          final slim = box.maxWidth < _kRoomyHeader;
          final row = Row(
            children: [
              // Everything that describes the room, in a row of its own, so the
              // button after it is not one more thing competing for the width:
              // a long name with no topic still gets the whole of what is left.
              Expanded(
                child: Row(
                  children: [
                    if (!slim) ...[
                      Icon(
                        header.isDirect ? Icons.alternate_email : Icons.tag,
                        size: 22,
                        color: colors.textFaint,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
      child: Row(
        children: [
          // Everything that describes the room, in a row of its own, so the
          // button after it is not one more thing competing for the width:
          // a long name with no topic still gets the whole of what is left.
          Expanded(
            child: Row(
              children: [
                if (header.isGroup)
                  RoomAvatar(
                    name: header.name,
                    seed: header.id,
                    mxcUri: header.avatarMxc,
                    faces: header.faces,
                    size: 30,
                  )
                else
                  Icon(
                    header.isDirect ? Icons.alternate_email : Icons.tag,
                    size: 22,
                    color: colors.textFaint,
                  ),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        header.name,
                        style: context.text.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (header.isEncrypted) ...[
                      const SizedBox(width: 8),
                      // A padlock is only reassuring if you know what it claims.
                      // Saying it out loud also distinguishes "encrypted" from
                      // "verified", which the icon cannot.
                      AppTooltip(
                        message: l10n.messagesRoomEndEnd,
                        child: Icon(
                          Icons.lock,
                          size: 14,
                          color: colors.success,
                        ),
                      ),
                    ],
                    // Before the topic, and outside the `Expanded` that holds it:
                    // a control that slides sideways as the topic is edited is a
                    // control people stop trusting themselves to hit.
                    // The call's control bar switches to the chat, so only the
                    // way back is offered here.
                    BackToCallPill(roomId: header.id),
                    if (header.topic.isNotEmpty) ...[
                      const SizedBox(width: 12),
                      Container(width: 1, height: 20, color: colors.divider),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: Text(
                          header.topic.replaceAll('\n', ' '),
                          style: context.text.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                      if (header.groupMembers case final count?)
                        Text(
                          l10n.memberCount(count),
                          key: const Key('chat_header_members'),
                          style: context.text.timestamp.copyWith(
                            color: colors.textMuted,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
              ),
              // Members are in the side card, and its button (at the far end,
              // where it stays put whatever the name and the topic do) opens and
              // closes it — for direct chats too, since the card has other tabs.
              if (pinsButton)
                Builder(
                  builder: (context) => AppTooltip(
                    message: pinCount == 1
                        ? l10n.pinnedMessage2
                        : l10n.idscountPinnedMessages(pinCount),
                    child: TextButton.icon(
                      key: const Key('chat_header_pins'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        foregroundColor: pinsTabOpen
                            ? colors.textHeader
                            : colors.textMuted,
                        backgroundColor: pinsTabOpen
                            ? colors.cardSelected
                            : null,
                        shape: context.shapes.row(),
                      ),
                      icon: Icon(
                        pinsTabOpen ? Icons.push_pin : Icons.push_pin_outlined,
                        size: 17,
                      ),
                      label: Text(
                        '$pinCount',
                        style: context.text.timestamp.copyWith(
                          fontWeight: FontWeight.w600,
                          color: pinsTabOpen
                              ? colors.textHeader
                              : colors.textMuted,
                        ),
                      ),
                      onPressed: pinsTabOpen
                          ? () => closePinnedTab(
                              ProviderScope.containerOf(context, listen: false),
                            )
                          : () => showPinnedMessages(context, header.id),
                    ),
                  ),
                ),
              const TransfersButton(),
              // A chat window's header has its own four buttons, after the
              // design's "Popout" board: call, members, on top, back.
              if (inWindow)
                ...windowButtons
              else ...[
                // A person is called from their chat; a room from its row in the
                // list.
                if (header.isDirect) _CallButton(header: header),
                ChatMoreButton(roomId: header.id),
                const SideCardButton(key: Key('chat_header_side_card')),
                if (!slim) ...openWindow,
              ],
              if (onSwap case final swap?)
                IconButton(
                  key: const Key('split_swap'),
                  tooltip: l10n.swapChats,
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.swap_horiz, color: colors.textMuted),
                  onPressed: swap,
                ),
              if (onClose case final close?)
                IconButton(
                  key: const Key('split_close'),
                  tooltip: l10n.closeSplitChat,
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close, color: colors.textMuted),
                  onPressed: close,
                ),
            ],
          );
          // Around the row in either case: resizing past the limit must not
          // replace the buttons, whose menus may be open.
          return IconButtonTheme(
            data: slim
                ? IconButtonThemeData(
                    style: IconButton.styleFrom(
                      fixedSize: const Size(32, 32),
                      minimumSize: const Size(32, 32),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  )
                : IconButtonTheme.of(context),
            child: row,
          );
        },
      ),
    );
  }

  /// In the main window, the way to a window of its own. Not where there
  /// are no chat windows (macOS): the room's menu opens a room beside there,
  /// and this room is on screen already.
  List<Widget> _openWindowButton(WidgetRef ref) {
    if (!chatWindowsSupported) return const [];
    return [
      Builder(
        builder: (context) => IconButton(
          key: const Key('chat_header_open_window'),
          tooltip: l10n.openInNewWindow,
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.open_in_new, color: context.colors.textMuted),
          onPressed: () => ref
              .read(chatWindowsProvider.notifier)
              .open(header.id, roomName: header.name),
        ),
      ),
    ];
  }

  /// In a chat window: start a call, the members card, keeping the window
  /// on top, and the way back to the main window.
  List<Widget> _chatWindowButtons(
    BuildContext context,
    WidgetRef ref,
    int viewId,
  ) {
    final windows = ref.read(chatWindowsProvider.notifier);
    final entry = ref.watch(
      chatWindowsProvider.select((entries) {
        for (final e in entries) {
          if (e.viewId == viewId) {
            return (onTop: e.onTop, members: e.membersOpen);
          }
        }
        return (onTop: false, members: false);
      }),
    );
    return [
      const SizedBox(width: 4),
      _CallButton(header: header, inWindow: true),
      const SizedBox(width: 2),
      ChatWindowHeaderButton(
        key: const Key('chat_window_members'),
        icon: Icons.view_sidebar_outlined,
        tooltip: l10n.showMembers,
        selected: entry.members,
        onPressed: () => windows.toggleMembers(viewId),
      ),
      const SizedBox(width: 2),
      ChatWindowHeaderButton(
        key: const Key('chat_window_on_top'),
        icon: Icons.push_pin_outlined,
        tooltip: entry.onTop ? l10n.alwaysOnTopOn : l10n.alwaysOnTop,
        selected: entry.onTop,
        onPressed: () => windows.setAlwaysOnTop(viewId, !entry.onTop),
      ),
      const SizedBox(width: 2),
      ChatWindowHeaderButton(
        key: const Key('chat_window_back'),
        icon: Icons.close_fullscreen,
        tooltip: l10n.backToMainWindow,
        onPressed: () => windows.bringBack(viewId),
      ),
    ];
  }
}

/// Starts or joins the room's call: in a chat window's header, and in the
/// main window's for a direct chat, where it is green while a call runs.
///
/// Not shown where there is no call to start or join, nor once we are in this
/// room's call: the switch between call and chat is beside the name then.
class _CallButton extends ConsumerWidget {
  const _CallButton({required this.header, this.inWindow = false});

  final RoomHeader header;

  /// In a chat window, whose header has buttons of its own.
  final bool inWindow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    final live = ref.watch(joinableCallRunningProvider(header.id));
    final joinability = header.voiceJoinability;
    final canStart =
        joinability == VoiceJoinability.joinable ||
        joinability == VoiceJoinability.needsEnabling;
    if (!canStart && !live) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.isInCallFor(header.id)) return const SizedBox.shrink();
        final colors = context.colors;
        final green = live && header.isDirect ? colors.voiceConnected : null;
        final tooltip = live ? l10n.joinCallProgress : l10n.startCall;
        void join() => joinVoiceCall(context, header.id, joinability);
        if (inWindow) {
          return ChatWindowHeaderButton(
            key: const Key('chat_window_call'),
            icon: Icons.call_outlined,
            tooltip: tooltip,
            color: green,
            onPressed: join,
          );
        }
        return IconButton(
          key: const Key('chat_header_call'),
          tooltip: tooltip,
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          style: IconButton.styleFrom(
            backgroundColor: green?.withValues(alpha: 0.18),
            shape: context.shapes.row(),
          ),
          icon: Icon(Icons.call_outlined, color: green ?? colors.textMuted),
          onPressed: join,
        );
      },
    );
  }
}

/// A button in a chat window's header: 32 px, an icon alone. Pressed (on)
/// as a light fill with a light icon, not in the accent colour.
class ChatWindowHeaderButton extends StatelessWidget {
  const ChatWindowHeaderButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool selected;

  /// Instead of the muted grey, with a light fill in the same colour.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return IconButton(
      tooltip: tooltip,
      isSelected: selected,
      onPressed: onPressed,
      icon: Icon(icon, size: 16, color: color ?? colors.textMuted),
      selectedIcon: Icon(icon, size: 16, color: colors.textPrimary),
      style:
          IconButton.styleFrom(
            fixedSize: const Size(32, 32),
            minimumSize: const Size(32, 32),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? colors.textPrimary.withValues(alpha: 0.14)
                  : color?.withValues(alpha: 0.18),
            ),
            overlayColor: WidgetStateProperty.resolveWith(
              (states) =>
                  states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.focused)
                  ? colors.textPrimary.withValues(alpha: 0.09)
                  : null,
            ),
          ),
    );
  }
}
