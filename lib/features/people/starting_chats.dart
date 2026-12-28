// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/util/display_name.dart';
import '../chat/message_drafts.dart';
import '../shell/selection_providers.dart';
import '../shell/split_view.dart';

/// How long the new room may take to come down sync before it counts as a
/// failure, to be tried again.
const _kArrivalPatience = Duration(seconds: 30);

/// How long to wait for the sync that files the room under direct messages.
/// The chat opens without it, too.
const _kMarkPatience = Duration(seconds: 5);

/// A direct chat that is being made on the homeserver.
@immutable
class StartingChat {
  const StartingChat({
    required this.userId,
    required this.name,
    this.avatarMxc,
    this.roomId,
    this.error,
  });

  final String userId;
  final String name;
  final String? avatarMxc;

  /// The room, once the homeserver has made it. Trying again after a failure
  /// goes on from here, rather than making a second one.
  final String? roomId;

  /// Why it did not work; null while it is still being made.
  final Object? error;

  /// What stands in for the room id wherever the open room is kept.
  String get id => startingChatId(userId);

  bool get failed => error != null;

  StartingChat _with({String? roomId, Object? error}) => StartingChat(
    userId: userId,
    name: name,
    avatarMxc: avatarMxc,
    roomId: roomId ?? this.roomId,
    error: error,
  );
}

/// The direct chats being made, newest first.
///
/// Making one takes several answers from the homeserver, so the chat is shown
/// at once under a stand-in id ([startingChatId]) and trades that for the room
/// once it is there: in whichever pane shows it, and with what was typed.
class StartingChats extends Notifier<List<StartingChat>> {
  final _running = <String, Future<String?>>{};
  final _became = <String, String>{};

  /// The one after the other: each writes the whole list of direct chats.
  Future<void> _marking = Future.value();

  /// The chat whose text field has the focus.
  String? _typingIn;

  /// The room that takes the focus over from it.
  String? _focusNext;

  @override
  List<StartingChat> build() {
    // Another account's chats are not this one's.
    ref.watch(clientProvider);
    _running.clear();
    _became.clear();
    _marking = Future.value();
    _typingIn = _focusNext = null;
    return const [];
  }

  /// Makes the direct chat with [userId], or goes on with one that failed.
  ///
  /// Answers its room id, or null when it did not work, which the chat itself
  /// then says. The chat is in the list as soon as this returns.
  Future<String?> start(String userId, {String? name, String? avatarMxc}) {
    if (_running[userId] case final running?) return running;
    final before = _of(userId);
    final chat =
        before?._with() ??
        StartingChat(
          userId: userId,
          name: displaySafeName(name ?? userId),
          avatarMxc: avatarMxc,
        );
    if (before == null) {
      state = [chat, ...state];
    } else {
      _put(chat);
    }
    return _running[userId] = _run(ref.read(clientProvider), chat);
  }

  Future<String?> _run(Client client, StartingChat chat) async {
    final userId = chat.userId;
    bool gone() => !ref.mounted || !identical(ref.read(clientProvider), client);
    try {
      final roomId = chat.roomId ?? await _create(client, userId);
      if (gone()) return null;
      _put(chat._with(roomId: roomId));
      await Future.wait([
        _mark(client, userId, roomId),
        _until(
          client,
          () => client.getRoomById(roomId)?.membership == Membership.join,
          _kArrivalPatience,
        ),
      ]);
      if (gone()) return null;
      _running.remove(userId);
      _handOver(chat.id, roomId);
      return roomId;
    } catch (error) {
      if (gone()) return null;
      _running.remove(userId);
      if (_of(userId) case final now?) _put(now._with(error: error));
      return null;
    }
  }

  /// As the SDK's `startDirectChat`, which also waits for everything a sync
  /// brings on, such as the device keys of everybody in all rooms.
  Future<String> _create(Client client, String userId) async {
    var encrypt = false;
    if (client.encryptionEnabled) {
      // Kept, not only asked for: a message sent as soon as the room is there
      // is encrypted for the devices known by then.
      bool known() =>
          client.userDeviceKeys[userId]?.deviceKeys.isNotEmpty ?? false;
      await client.updateUserDeviceKeys(additionalUsers: {userId});
      encrypt = known() || await client.userOwnsEncryptionKeys(userId);
      if (encrypt && !known()) {
        await client.updateUserDeviceKeys(additionalUsers: {userId});
      }
    }
    return client.createRoom(
      invite: [userId],
      isDirect: true,
      preset: CreateRoomPreset.trustedPrivateChat,
      initialState: [
        if (encrypt)
          StateEvent(
            type: EventTypes.Encryption,
            content: {
              'algorithm': Client.supportedGroupEncryptionAlgorithms.first,
            },
          ),
      ],
    );
  }

  /// Files the room under direct messages, and waits for that to come back.
  Future<void> _mark(Client client, String userId, String roomId) {
    final marked = _marking.then((_) async {
      await Room(id: roomId, client: client).addToDirectChat(userId);
      try {
        await _until(
          client,
          () => client.directChats[userId]?.contains(roomId) ?? false,
          _kMarkPatience,
        );
      } on TimeoutException {
        // The homeserver has it; the list follows when the sync does.
      }
    });
    _marking = marked.then((_) {}, onError: (_) {});
    return marked;
  }

  static Future<void> _until(
    Client client,
    bool Function() test,
    Duration patience,
  ) async {
    if (test()) return;
    await client.onSync.stream.firstWhere((_) => test()).timeout(patience);
  }

  void _handOver(String id, String roomId) {
    final drafts = ref.read(messageDraftsProvider.notifier);
    final typed = drafts.forRoom(id);
    if (typed.isNotEmpty) drafts.set(roomId, typed);
    drafts.clear(id);
    if (_typingIn == id) _focusNext = roomId;
    _became[id] = roomId;
    ref.read(splitViewProvider.notifier).replace(id, roomId);
    _remove(id);
  }

  /// Takes back a chat that could not be made.
  void dismiss(StartingChat chat) {
    ref.read(messageDraftsProvider.notifier).clear(chat.id);
    ref.read(splitViewProvider.notifier).replace(chat.id, null);
    _remove(chat.id);
  }

  /// The room the chat [id] has become, if it has.
  String? becameOf(String? id) => _became[id];

  /// Told by the text field of the chat [id].
  void typingIn(String id, {required bool focused}) {
    if (focused) {
      _typingIn = id;
    } else if (_typingIn == id) {
      _typingIn = null;
    }
  }

  /// Whether the composer of [roomId] goes on where the text field of the
  /// chat it was before had the focus.
  bool takesFocus(String roomId) => _focusNext == roomId;

  void focusTaken(String roomId) {
    if (_focusNext == roomId) _focusNext = null;
  }

  StartingChat? _of(String userId) =>
      state.where((chat) => chat.userId == userId).firstOrNull;

  void _put(StartingChat chat) => state = [
    for (final other in state) other.userId == chat.userId ? chat : other,
  ];

  void _remove(String id) => state = [
    for (final chat in state)
      if (chat.id != id) chat,
  ];
}

final startingChatsProvider =
    NotifierProvider<StartingChats, List<StartingChat>>(StartingChats.new);

/// The chat being made that [id] stands for, if any.
final startingChatProvider = Provider.family<StartingChat?, String>(
  (ref, id) => isStartingChat(id)
      ? ref
            .watch(startingChatsProvider)
            .where((chat) => chat.id == id)
            .firstOrNull
      : null,
);
