// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../activity/activity_navigation.dart';
import '../chat/composer_insert.dart';
import '../rooms/room_list_item.dart';
import '../voice/join_voice_action.dart';

/// The direct chat with [userId], made if there is none yet, then opened.
///
/// Returns its id, or null when the homeserver refused (reported in a
/// snackbar).
Future<String?> messagePerson(
  BuildContext context,
  WidgetRef ref,
  String userId,
) async {
  final client = ref.read(clientProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final roomId =
        client.getDirectChatFromUserId(userId) ??
        await client.startDirectChat(userId);
    openRoom(ref, roomId);
    return roomId;
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text('Could not start a chat: $error')),
    );
    return null;
  }
}

/// Opens the direct chat with [userId] and joins its call, with the same
/// consent step as every other way into a call.
Future<void> callPerson(
  BuildContext context,
  WidgetRef ref,
  String userId,
) async {
  final roomId = await messagePerson(context, ref, userId);
  if (roomId == null || !context.mounted) return;
  final room = ref.read(clientProvider).getRoomById(roomId);
  if (room == null) return;
  await joinVoiceCall(
    context,
    ref,
    roomId,
    RoomListItem.from(room).voiceJoinability,
  );
}

/// Types `@name` into the composer of [roomId].
void mentionPerson(WidgetRef ref, String roomId, String displayName) =>
    ref.read(composerInsertProvider.notifier).insert(roomId, '@$displayName');

Future<void> copyUserId(BuildContext context, String userId) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  await Clipboard.setData(ClipboardData(text: userId));
  messenger?.showSnackBar(const SnackBar(content: Text('User ID copied.')));
}

/// Whether a room can take a mention from here: joined, and not a space.
bool canMentionIn(Client client, String? roomId) {
  if (roomId == null) return false;
  final room = client.getRoomById(roomId);
  return room != null && !room.isSpace && room.membership == Membership.join;
}
