// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../shell/split_view.dart';
import '../../core/providers/injected_providers.dart';
import '../activity/activity_navigation.dart';
import '../chat/composer_insert.dart';
import '../rooms/room_list_item.dart';
import '../spaces/space_summary.dart';
import '../voice/floating/side_call.dart';
import '../voice/join_voice_action.dart';
import '../../l10n/l10n.dart';
import '../common/notice.dart';
import '../common/emoji_text.dart';

/// The direct chat with [userId], made if there is none yet, then opened.
///
/// Returns its id, or null when the homeserver refused (reported in a
/// notice).
///
/// Takes no WidgetRef: starting a chat waits for the homeserver, and the card
/// it is usually started from has closed by then.
Future<String?> messagePerson(BuildContext context, String userId) async {
  final providers = ProviderScope.containerOf(context, listen: false);
  final client = providers.read(clientProvider);
  final notices = Notices.maybeOf(context);
  try {
    final untouched = providers.read(splitViewProvider.notifier).untouched();
    final roomId =
        client.getDirectChatFromUserId(userId) ??
        await client.startDirectChat(userId);
    // Sync may not have said yet that it is a direct chat.
    openRoomIn(
      providers,
      roomId,
      spaceId: kHomeSpaceId,
      takeFocus: untouched(),
    );
    return roomId;
  } catch (error) {
    notices?.failed(l10n.couldNotStartChat(error));
    return null;
  }
}

/// Opens the direct chat with [userId] and joins its call, with the same
/// consent step as every other way into a call.
Future<void> callPerson(BuildContext context, String userId) async {
  // Opening the chat may close the page this was asked from, and joining may
  // have a question to ask after that.
  final host = Navigator.of(context, rootNavigator: true).context;
  final roomId = await messagePerson(context, userId);
  if (roomId == null || !host.mounted) return;
  final client = ProviderScope.containerOf(
    host,
    listen: false,
  ).read(clientProvider);
  final room = client.getRoomById(roomId);
  if (room == null) return;
  await joinVoiceCall(host, roomId, RoomListItem.from(room).voiceJoinability);
}

/// Types `@name` into the composer of [roomId], bringing its chat on screen
/// first. [context] has to be mounted, and in the window it was asked for in.
void mentionPerson(
  BuildContext context,
  WidgetRef ref,
  String roomId,
  String displayName,
) {
  showChatOf(context, ref, roomId);
  // Once the chat is there: before that, a composer that is about to go could
  // take the text with it.
  final insert = ref.read(composerInsertProvider.notifier);
  WidgetsBinding.instance
    ..addPostFrameCallback((_) => insert.insert(roomId, '@$displayName'))
    ..ensureVisualUpdate();
}

Future<void> copyUserId(BuildContext context, String userId) async {
  final notices = Notices.maybeOf(context);
  await Clipboard.setData(ClipboardData(text: userId));
  notices?.done(l10n.userIDCopied);
}

/// Whether a room can take a mention from here: joined, and not a space.
bool canMentionIn(Client client, String? roomId) {
  if (roomId == null) return false;
  final room = client.getRoomById(roomId);
  return room != null && !room.isSpace && room.membership == Membership.join;
}

/// Hides everything [userId] sends, after asking. The SDK reloads the rooms
/// from the server afterwards, so their old messages go too.
Future<void> ignorePerson(
  BuildContext context,
  WidgetRef ref,
  String userId,
  String name,
) async {
  final notices = Notices.maybeOf(context);
  // Taken now: [ref] may belong to a card that is gone once the dialog
  // returns.
  final client = ref.read(clientProvider);
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: EmojiText(l10n.ignoreName(name)),
      content: Text(l10n.theirMessagesInvitesHidden),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        TextButton(
          key: const Key('ignore_confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.ignore),
        ),
      ],
    ),
  );
  if (sure != true) return;
  try {
    // Direct chats stay: leaving them is a separate, visible choice.
    await client.ignoreUser(userId, leaveRooms: false);
  } catch (error) {
    notices?.failed(l10n.couldNotIgnoreName(name, error));
  }
}

/// Shows [userId]'s messages again.
Future<void> unignorePerson(
  BuildContext context,
  WidgetRef ref,
  String userId,
) async {
  final notices = Notices.maybeOf(context);
  try {
    await ref.read(clientProvider).unignoreUser(userId);
  } catch (error) {
    notices?.failed(l10n.couldNotStopIgnoring(userId, error));
  }
}
