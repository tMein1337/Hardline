// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../chat/composer_focus.dart';
import '../chat/chat_prefs.dart';
import '../chat/message_drafts.dart';
import '../chat/widgets/composer_card.dart';
import '../common/emoji_text.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../notifications/push_routes.dart';
import '../phone/phone_call.dart';
import '../phone/phone_chat.dart';
import '../phone/phone_layout.dart';
import '../shell/floating/floating_card.dart';
import '../shell/floating/side_card_button.dart';
import 'person_actions.dart';
import 'starting_chats.dart';

/// A direct chat while it is being made: laid out like the chat it is about
/// to be, so that nothing moves when that takes its place.
class StartingChatView extends StatelessWidget {
  const StartingChatView({
    super.key,
    required this.chat,
    this.onClose,
    this.onSwap,
  });

  final StartingChat chat;

  /// As on `ChatHeader`: set on the second of two chats side by side.
  final VoidCallback? onClose;
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context) {
    final phone = isPhoneLayout(context);
    final margin = phone ? 8.0 : kCardMargin;
    final safe = phone ? MediaQuery.paddingOf(context) : EdgeInsets.zero;
    return Padding(
      padding: safe + EdgeInsets.all(margin),
      child: Column(
        key: const Key('starting_chat'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FloatingCard(
            child: _Header(chat: chat, onClose: onClose, onSwap: onSwap),
          ),
          // The way back to a running call, whose bar the chat covers.
          if (phone) PhoneCallStrip(roomId: chat.id),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: _Status(chat: chat),
              ),
            ),
          ),
          _Composer(key: ValueKey(chat.id), chat: chat),
        ],
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({required this.chat, this.onClose, this.onSwap});

  final StartingChat chat;
  final VoidCallback? onClose;
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final phone = isPhoneLayout(context);
    Widget button(Key key, IconData icon, String label, VoidCallback onTap) =>
        IconButton(
          key: key,
          tooltip: label,
          iconSize: 18,
          visualDensity: phone ? null : VisualDensity.compact,
          constraints: phone
              ? const BoxConstraints.tightFor(
                  width: kPhoneTouchTarget,
                  height: kPhoneTouchTarget,
                )
              : null,
          icon: Icon(icon, color: colors.textMuted),
          onPressed: onTap,
        );
    return SizedBox(
      height: phone ? 56 : context.metrics.headerHeight + 8,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: phone ? 4 : 16),
        child: Row(
          children: [
            if (phone)
              button(
                const Key('phone_chat_back'),
                Icons.arrow_back_ios_new,
                l10n.back,
                () => closePhoneChat(ref),
              )
            else ...[
              Icon(Icons.alternate_email, size: 22, color: colors.textFaint),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: EmojiText(
                chat.name,
                style: context.text.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!phone) const SideCardButton(key: Key('chat_header_side_card')),
            if (onSwap case final swap?)
              button(
                const Key('split_swap'),
                Icons.swap_horiz,
                l10n.swapChats,
                swap,
              ),
            if (onClose case final close?)
              button(
                const Key('split_close'),
                Icons.close,
                l10n.closeSplitChat,
                close,
              ),
          ],
        ),
      ),
    );
  }
}

/// Who it is with, and how it is going.
class _Status extends ConsumerWidget {
  const _Status({required this.chat});

  final StartingChat chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final starting = ref.read(startingChatsProvider.notifier);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MxAvatar(
          name: chat.name,
          seed: chat.userId,
          mxcUri: chat.avatarMxc,
          size: 72,
        ),
        const SizedBox(height: 12),
        EmojiText(
          chat.name,
          style: context.text.title,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        if (!chat.failed)
          Semantics(
            liveRegion: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _Spinner(size: 14),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(l10n.startingChat, style: context.text.subtitle),
                ),
              ],
            ),
          )
        else ...[
          Semantics(
            liveRegion: true,
            child: Text(
              l10n.couldNotStartThisChat,
              key: const Key('starting_chat_failed'),
              style: context.text.username.copyWith(color: colors.danger),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(
              startingChatReason(chat.error!),
              style: context.text.subtitle,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              TextButton(
                key: const Key('starting_chat_close'),
                onPressed: () => starting.dismiss(chat),
                child: Text(l10n.close),
              ),
              FilledButton(
                key: const Key('starting_chat_retry'),
                onPressed: () => unawaited(startAgain(context, chat)),
                child: Text(l10n.tryAgain),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Takes the text already; the chat's own composer goes on with it. Anything
/// else has to wait for the room.
class _Composer extends ConsumerStatefulWidget {
  const _Composer({super.key, required this.chat});

  final StartingChat chat;

  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer> {
  late final _text = EmojiEditingController(
    text: ref.read(roomDraftProvider(widget.chat.id)),
  );
  final _focus = FocusNode();
  late final StartingChats _starting;

  @override
  void initState() {
    super.initState();
    // For [dispose], which may not use `ref` any more.
    _starting = ref.read(startingChatsProvider.notifier);
    _focus.addListener(() {
      // Held down since before.
      _heldEnter =
          _focus.hasFocus &&
          HardwareKeyboard.instance.logicalKeysPressed.any(_enters.contains);
      _starting.typingIn(
        widget.chat.id,
        cursor: _focus.hasFocus ? () => _text.selection : null,
      );
    });
    _starting.addField(widget.chat.id, _takeFocus);
    if (!_starting.takesFocus(widget.chat.id)) return;
    _starting.focusTaken(widget.chat.id);
    _takeFocus();
  }

  void _takeFocus({bool now = false}) {
    if (!now) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _takeFocus(now: true))
        ..ensureVisualUpdate();
      return;
    }
    // Not on a phone, where the keyboard would come up unasked.
    if (!mounted || isPhoneLayout(context)) return;
    if (ModalRoute.isCurrentOf(context) ?? true) _focus.requestFocus();
  }

  @override
  void dispose() {
    _starting.removeField(widget.chat.id, _takeFocus);
    _starting.typingIn(widget.chat.id);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The [ComposerFocus.returnedAt] since when a key was pressed here.
  DateTime? _pressedSince;

  /// Whether an Enter is down that may be held since before coming back, see
  /// the chat's own composer. Here it only ever makes new lines.
  bool _heldEnter = false;
  static final _enters = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  };

  /// The keys that send in the chat's own composer do nothing yet.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        !event.synthesized &&
        !modifierKeys.contains(event.logicalKey)) {
      final returnedAt = ref.read(composerFocusProvider.notifier).returnedAt;
      _heldEnter =
          _enters.contains(event.logicalKey) &&
          !HardwareKeyboard.instance.isShiftPressed &&
          returnedAt != null &&
          returnedAt != _pressedSince &&
          DateTime.now().difference(returnedAt) <
              const Duration(milliseconds: 1200);
      _pressedSince = returnedAt;
    }
    if (_heldEnter && _enters.contains(event.logicalKey)) {
      if (event is KeyUpEvent) _heldEnter = false;
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent || event.logicalKey != LogicalKeyboardKey.enter) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final plain = !keys.isControlPressed && !keys.isMetaPressed;
    final newLine =
        keys.isShiftPressed ||
        plain && ref.read(chatPrefsProvider).ctrlEnterSends;
    return newLine ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return UnsavedInput(
      unsaved: () => _text.text.trim().isNotEmpty,
      staysUnderChat: true,
      child: FloatingCard(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              spacing: 6,
              children: [
                ComposerIconButton(
                  icon: Icons.add,
                  tooltip: l10n.add,
                  onPressed: null,
                ),
                Expanded(
                  child: Focus(
                    onKeyEvent: _onKey,
                    child: TextField(
                      key: const Key('starting_chat_field'),
                      controller: _text,
                      focusNode: _focus,
                      onChanged: (text) => ref
                          .read(messageDraftsProvider.notifier)
                          .set(widget.chat.id, text),
                      style: context.text.inputText,
                      maxLines: 8,
                      minLines: 1,
                      cursorColor: colors.textHeader,
                      decoration: InputDecoration(
                        hintText: l10n.messageNameHint(widget.chat.name),
                        hintStyle: context.text.inputText.copyWith(
                          color: colors.textFaint,
                        ),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 12,
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                ),
                ComposerSendButton(onPressed: null, tooltip: l10n.send),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The row of a chat that is being made, above the direct chats there are.
class StartingChatTile extends StatelessWidget {
  const StartingChatTile({
    super.key,
    required this.chat,
    required this.selected,
    required this.onTap,
  });

  final StartingChat chat;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final phone = isPhoneLayout(context);
    return Hoverable(
      key: Key('starting_chat_tile_${chat.userId}'),
      onTap: onTap,
      builder: (context, hovered) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        child: Container(
          height: phone ? 52 : 34,
          decoration: ShapeDecoration(
            color: selected
                ? colors.cardSelected
                : hovered
                ? colors.listItemHover
                : Colors.transparent,
            shape: context.shapes.row(),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              MxAvatar(
                name: chat.name,
                seed: chat.userId,
                mxcUri: chat.avatarMxc,
                size: phone ? 34 : 24,
              ),
              SizedBox(width: phone ? 12 : 8),
              Expanded(
                child: EmojiText(
                  chat.name,
                  style: selected || hovered
                      ? context.text.channelNameActive
                      : context.text.channelName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              if (chat.failed)
                Icon(
                  Icons.error_outline,
                  size: 16,
                  color: colors.danger,
                  semanticLabel: l10n.couldNotStartThisChat,
                )
              else
                const _Spinner(size: 13),
            ],
          ),
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CircularProgressIndicator(
      strokeWidth: 2,
      color: context.colors.textMuted,
    ),
  );
}
