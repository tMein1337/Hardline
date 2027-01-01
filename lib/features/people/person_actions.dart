// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/hardline_client.dart';
import '../shell/chat_windows.dart';
import '../shell/selection_providers.dart';
import '../shell/split_view.dart';
import 'starting_chats.dart';
import '../../core/providers/injected_providers.dart';
import '../activity/activity_navigation.dart';
import '../chat/composer_insert.dart';
import '../rooms/room_list_item.dart';
import '../spaces/space_summary.dart';
import '../voice/call_controller_provider.dart';
import '../voice/direct_calls/direct_calls.dart';
import '../voice/floating/side_call.dart';
import '../voice/join_voice_action.dart';
import '../voice/livekit_call_controller.dart';
import '../../l10n/l10n.dart';
import '../common/notice.dart';
import '../common/emoji_text.dart';

/// The direct chat with [userId], made if there is none yet, then opened.
///
/// Returns its id, or null when the homeserver refused.
///
/// Takes no WidgetRef: starting a chat waits for the homeserver, and the card
/// it is usually started from has closed by then.
///
/// A new one opens at once and says itself that it is being made, or that it
/// could not be; [name] and [avatarMxc] are what it shows until then.
Future<String?> messagePerson(
  BuildContext context,
  String userId, {
  String? name,
  String? avatarMxc,
}) async {
  final providers = ProviderScope.containerOf(context, listen: false);
  final client = providers.read(clientProvider);
  final notices = Notices.maybeOf(context);
  if (_isLoadingAnew(client, notices)) return null;
  // Sync may not have said yet that it is a direct chat.
  void open(String roomId) =>
      openRoomIn(providers, roomId, spaceId: kHomeSpaceId);
  final starting = providers.read(startingChatsProvider.notifier);
  // One asked for before; now it may be only about writing.
  starting.forgetCall(userId);
  final there = starting.isStarting(userId)
      ? null
      : starting.justMade(userId) ?? starting.directChatWith(userId);
  // One they have asked for is joined first, as part of starting.
  if (there != null &&
      !providers.read(heldBackRoomsProvider).contains(there) &&
      client.getRoomById(there)?.membership == Membership.join) {
    open(there);
    return there;
  }
  final id = startingChatId(userId);
  final started = starting.start(userId, name: name, avatarMxc: avatarMxc);
  final visible = providers.read(visibleRoomIdsProvider).contains(id);
  if (!visible) starting.focusOnOpen(id);
  open(id);
  if (visible) starting.focusNow(id);
  final roomId = await started;
  if (roomId == null) _sayIfUnseen(providers, notices, id);
  return roomId;
}

/// Says so if the rooms are loaded anew, as after ignoring somebody. A chat
/// that is only missing would be made a second time.
bool _isLoadingAnew(Client client, Notices? notices) {
  if (client is! HardlineClient || !client.isLoadingAnew) return false;
  notices?.failed(l10n.syncNotReady);
  return true;
}

/// Tries [chat], which failed, once more.
Future<void> startAgain(BuildContext context, StartingChat chat) async {
  final providers = ProviderScope.containerOf(context, listen: false);
  final notices = Notices.maybeOf(context);
  if (_isLoadingAnew(providers.read(clientProvider), notices)) return;
  final starting = providers.read(startingChatsProvider.notifier);
  if (await starting.start(chat.userId) != null) return;
  _sayIfUnseen(providers, notices, chat.id);
}

/// Says that the chat [id] failed to whoever is somewhere else by now: the
/// chat that says so itself is not on screen.
void _sayIfUnseen(ProviderContainer providers, Notices? notices, String id) {
  if (providers.read(visibleRoomIdsProvider).contains(id)) return;
  if (providers.read(startingChatProvider(id))?.error case final error?) {
    notices?.failed(l10n.couldNotStartChat(startingChatReason(error)));
  }
}

/// How long after asking for a call it is still joined.
const _kCallPatience = Duration(minutes: 3);

/// Opens the direct chat with [userId] and joins its call, with the same
/// consent step as every other way into a call.
Future<void> callPerson(
  BuildContext context,
  String userId, {
  String? name,
  String? avatarMxc,
}) async {
  // Opening the chat may close the page this was asked from, and joining may
  // have a question to ask after that.
  final host = Navigator.of(context, rootNavigator: true).context;
  final providers = ProviderScope.containerOf(host, listen: false);
  final asked = DateTime.now();
  Object? inCall() {
    // Not one that only rings.
    final direct = providers.read(directCallsProvider).call;
    if (direct != null && !direct.isRinging) return direct;
    final call = providers.read(callControllerProvider);
    return switch (call.status) {
      CallStatus.joining || CallStatus.connected => call.roomId,
      _ => null,
    };
  }

  final before = inCall();
  final starting = providers.read(startingChatsProvider.notifier);
  final opening = messagePerson(
    context,
    userId,
    name: name,
    avatarMxc: avatarMxc,
  );
  final stillAsked = starting.askForCall(userId);
  var roomId = await opening;
  // Late, or by trying again. Not after long: nobody expects a call then.
  roomId ??= await starting.made(userId);
  if (!stillAsked()) return;
  if (DateTime.now().difference(asked) > _kCallPatience) return;
  if (roomId == null || !host.mounted) return;
  // Making the chat took a while, and they have gone somewhere else.
  if (!providers.read(visibleRoomIdsProvider).contains(roomId) &&
      !providers.read(roomsInWindowsProvider).contains(roomId)) {
    return;
  }
  // Or have joined another call, which this one would end.
  if (inCall() case final now? when now != before) return;
  final room = providers.read(clientProvider).getRoomById(roomId);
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
