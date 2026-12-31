// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../common/app_tooltip.dart';
import '../common/emoji_text.dart';
import '../phone/phone_layout.dart';
import '../rooms/room_list_provider.dart';
import '../shell/floating/floating_card.dart';
import 'encryption_down.dart';
import 'starting_chats.dart';

/// Why a new chat with people is not encrypted.
enum PlainChatReason {
  /// The homeserver will not have it.
  homeserver,

  /// None of the person's devices can read encrypted messages.
  person,

  /// Nor could this app.
  build,

  /// Somebody else made the room, or it was made before.
  unknown,
}

/// A room as one account sees it: two of them here may both be in it, and the
/// reason is about the one that made it.
typedef PlainChat = ({String? account, String roomId});

/// Why, and who it is with for [PlainChatReason.person]: the room may go by
/// another name.
typedef PlainChatNews = ({PlainChatReason reason, PlainChatPerson? person});

typedef PlainChatPerson = ({String userId, String name});

/// The new direct and group chats that turned out unencrypted, until the note
/// that says so is put away.
class PlainChats extends Notifier<Map<PlainChat, PlainChatNews>> {
  @override
  Map<PlainChat, PlainChatNews> build() => const {};

  /// A reason that is known stays.
  void add(PlainChat chat, PlainChatReason reason, {PlainChatPerson? person}) {
    if (reason == PlainChatReason.unknown && state.containsKey(chat)) return;
    state = {...state, chat: (reason: reason, person: person)};
  }

  void dismiss(PlainChat chat) => state = {...state}..remove(chat);
}

final plainChatsProvider =
    NotifierProvider<PlainChats, Map<PlainChat, PlainChatNews>>(PlainChats.new);

/// Whether a person has a device that can read encrypted messages. The SDK only
/// learns that some time after the sync that encrypts the room.
final _hasDeviceProvider = Provider.autoDispose.family<bool, String?>((
  ref,
  userId,
) {
  ref.watch(matrixTickProvider);
  final keys = ref.watch(clientProvider).userDeviceKeys[userId];
  return keys?.deviceKeys.isNotEmpty ?? false;
});

/// A chat's [composer], and above it that the chat is not encrypted while that
/// is news, or that this app cannot encrypt for it. Sending does not wait for
/// the first to be put away, but for the second.
class PlainChatNote extends StatefulWidget {
  const PlainChatNote({
    super.key,
    required this.roomId,
    required this.composer,
  });

  final String roomId;

  /// Scrolls by itself where it is taller than the space.
  final Widget composer;

  @override
  State<PlainChatNote> createState() => _PlainChatNoteState();
}

class _PlainChatNoteState extends State<PlainChatNote> {
  final SendAnyway _send = ValueNotifier(null);

  @override
  void dispose() {
    _send.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Only what the composer leaves, down to nothing.
        Flexible(
          child: ClipRect(
            clipper: const _BesideShadow(),
            child: SingleChildScrollView(
              primary: false,
              clipBehavior: Clip.none,
              child: _Note(roomId: widget.roomId, send: _send),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: SendAnywayScope(send: _send, child: widget.composer),
        ),
      ],
    ),
  );
}

/// Leaves the shadow of the note, which is outside of it.
class _BesideShadow extends CustomClipper<Rect> {
  const _BesideShadow();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-40, -12, size.width + 40, size.height);

  @override
  bool shouldReclip(_BesideShadow old) => false;
}

class _Note extends ConsumerWidget {
  const _Note({required this.roomId, required this.send});

  final String roomId;
  final SendAnyway send;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(encryptionDownProvider(roomId))) {
      return EncryptionDownCard(send: send);
    }
    final client = ref.watch(clientProvider);
    final chat = (account: client.userID, roomId: roomId);
    final news = ref.watch(plainChatsProvider.select((s) => s[chat]));
    final header = ref.watch(roomHeaderProvider(roomId));
    if (news == null || header == null) return const SizedBox.shrink();
    // It can still be encrypted later, from here or another device, or by the
    // homeserver.
    final settled =
        header.isEncrypted &&
        switch (news.reason) {
          // Encrypted for nobody, until they have a device.
          PlainChatReason.person => ref.watch(
            _hasDeviceProvider(news.person?.userId),
          ),
          _ => true,
        };
    if (settled) return const SizedBox.shrink();
    final colors = context.colors;
    final phone = isPhoneLayout(context);
    // The chat is encrypted, but they cannot read it.
    final unread = header.isEncrypted && news.reason == PlainChatReason.person;
    final why = switch (news.reason) {
      PlainChatReason.homeserver => l10n.homeserverAllowsNoEncryption,
      PlainChatReason.person => l10n.personCannotReadEncrypted(
        news.person?.name ?? header.name,
      ),
      PlainChatReason.build => l10n.encryptionUnavailableBuild,
      PlainChatReason.unknown => null,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FloatingCard(
        key: const Key('plain_chat_note'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.lock_open, size: 20, color: colors.warning),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (unread)
                        EmojiText(why!, style: context.text.username)
                      else
                        Text(
                          l10n.chatNotEncrypted,
                          style: context.text.username,
                        ),
                      if (why != null && !unread)
                        EmojiText(why, style: context.text.subtitle),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Part of the text field, which would lose the focus otherwise.
              TextFieldTapRegion(
                child: TextButton(
                  key: const Key('plain_chat_note_ok'),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.textHeader,
                    backgroundColor: colors.textHeader.withValues(alpha: 0.1),
                    minimumSize: phone
                        ? const Size.square(kPhoneTouchTarget)
                        : null,
                  ),
                  onPressed: () =>
                      ref.read(plainChatsProvider.notifier).dismiss(chat),
                  child: Text(l10n.ok),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The padlock beside a chat's name: closed when it is encrypted, crossed out
/// when this app cannot encrypt for it, and open when it is a chat with people
/// that is not. Other rooms often are not on purpose, and get none.
class EncryptionMark extends ConsumerWidget {
  const EncryptionMark({
    super.key,
    required this.header,
    required this.size,
    required this.gap,
  });

  final RoomHeader header;
  final double size;

  /// The space before it.
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final encrypted = header.isEncrypted;
    final down = ref.watch(encryptionDownProvider(header.id));
    if (!header.isEncrypted &&
        (!header.isDirect ||
            // Not known yet.
            ref.watch(
              heldBackRoomsProvider.select(
                (rooms) => rooms.contains(header.id),
              ),
            ))) {
      return const SizedBox.shrink();
    }
    final colors = context.colors;
    // A padlock is only reassuring if you know what it claims. Saying it out
    // loud also distinguishes "encrypted" from "verified", which the icon
    // cannot.
    return Padding(
      padding: EdgeInsets.only(left: gap),
      child: AppTooltip(
        message: down
            ? l10n.encryptionDown
            : encrypted
            ? l10n.messagesRoomEndEnd
            : l10n.messagesChatNotEncrypted,
        child: Icon(
          down
              ? Icons.no_encryption
              : encrypted
              ? Icons.lock
              : Icons.lock_open,
          size: size,
          color: encrypted && !down ? colors.success : colors.warning,
        ),
      ),
    );
  }
}
