// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/util/display_name.dart';
import '../../l10n/l10n.dart';
import '../chat/message_drafts.dart';
import '../shell/selection_providers.dart';
import '../shell/split_view.dart';

/// How long the new room may take to come down sync before it counts as a
/// failure, to be tried again.
const _kArrivalPatience = Duration(seconds: 30);

/// How long to wait for the sync that files the room under direct messages.
/// The chat opens without it, too.
const _kMarkPatience = Duration(seconds: 5);

/// How long the homeserver may take to answer. Without a limit of our own, a
/// connection that stalls would leave the chat starting for good.
const _kAnswerPatience = Duration(seconds: 30);

/// Making the room takes longer: the homeserver asks the other person's.
const _kCreatePatience = Duration(minutes: 1);

/// The homeserver of the person did not say whether they can read encrypted
/// messages. A room made now would stay unencrypted for good.
class PersonUnreachable implements Exception {
  const PersonUnreachable();

  @override
  String toString() => l10n.theirHomeserverDidNotAnswer;
}

/// What to say about why a chat could not be started.
String startingChatReason(Object error) => switch (error) {
  TimeoutException() => l10n.homeserverDidNotAnswer,
  MatrixException(:final errorMessage) => errorMessage,
  _ => '$error',
};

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
  final _learning = <String, Future<void>>{};

  /// The one after the other: each writes the whole list of direct chats.
  Future<void> _marking = Future.value();

  /// The chat whose text field has the focus.
  String? _typingIn;

  /// The room that takes the focus over from it.
  String? _focusNext;

  @override
  List<StartingChat> build() {
    // Another account's chats are not this one's.
    final client = ref.watch(clientProvider);
    final syncs = client.onSync.stream.listen((_) => _settle(client));
    ref.onDispose(syncs.cancel);
    // Nor is what was typed for them, and the stand-in ids are the same.
    scheduleMicrotask(() {
      if (ref.mounted) ref.read(messageDraftsProvider.notifier).clearStarting();
    });
    _running.clear();
    _became.clear();
    _learning.clear();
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
    try {
      final roomId = chat.roomId ?? await _create(client, userId);
      if (_gone(client)) return null;
      _put(chat._with(roomId: roomId));
      await Future.wait([
        _mark(client, userId, roomId),
        _arrive(client, userId, roomId),
      ]);
      if (_gone(client)) return null;
      _running.remove(userId);
      _handOver(chat.id, roomId);
      return roomId;
    } catch (error) {
      if (_gone(client)) return null;
      _running.remove(userId);
      if (_of(userId) case final now?) _put(now._with(error: error));
      // It may have worked all the same, with only the answer lost.
      _settle(client);
      return _became[chat.id];
    }
  }

  bool _gone(Client client) =>
      !ref.mounted || !identical(ref.read(clientProvider), client);

  /// Opens the chats that failed but are there after all: the room came later
  /// than expected, or was made from another device.
  void _settle(Client client) {
    for (final chat in state.where((chat) => chat.failed).toList()) {
      final roomId = client.getDirectChatFromUserId(chat.userId);
      if (client.getRoomById(roomId ?? '')?.membership == Membership.join) {
        _handOver(chat.id, roomId!);
      }
    }
  }

  /// As the SDK's `startDirectChat`, which also waits for everything a sync
  /// brings on, such as the device keys of everybody in all rooms.
  Future<String> _create(Client client, String userId) async {
    final encrypt = await _canRead(client, userId).timeout(_kAnswerPatience);
    if (encrypt) unawaited(_learnKeys(client, userId));
    final made = client.createRoom(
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
    return made.timeout(
      _kCreatePatience,
      onTimeout: () {
        // Should the answer come yet, that room is the one to go on with.
        made.then((roomId) => _madeLate(client, userId, roomId)).ignore();
        throw TimeoutException(null, _kCreatePatience);
      },
    );
  }

  void _madeLate(Client client, String userId, String roomId) {
    if (_gone(client)) return;
    final chat = _of(userId);
    if (chat == null || !chat.failed || chat.roomId != null) return;
    _put(chat._with(roomId: roomId, error: chat.error));
    unawaited(start(userId));
  }

  static bool _known(Client client, String userId) =>
      client.userDeviceKeys[userId]?.deviceKeys.isNotEmpty ?? false;

  /// Whether [userId] has devices that can read encrypted messages.
  Future<bool> _canRead(Client client, String userId) async {
    if (!client.encryptionEnabled) return false;
    if (_known(client, userId)) return true;
    final keys = await client.queryKeys({userId: []}, timeout: 10000);
    if (keys.deviceKeys?[userId]?.isNotEmpty ?? false) return true;
    // Their server not answering is not the same as having no devices.
    if (keys.failures?.containsKey(userId.domain) ?? false) {
      throw const PersonUnreachable();
    }
    return false;
  }

  /// Has the SDK keep the devices of [userId]: a message sent as soon as the
  /// room is there is encrypted for the ones known by then. It asks about
  /// others as well, which can take a while, so this runs beside the rest.
  Future<void> _learnKeys(Client client, String userId) {
    if (_known(client, userId)) return Future.value();
    return _learning[userId] ??= client
        .updateUserDeviceKeys(additionalUsers: {userId})
        .timeout(_kAnswerPatience, onTimeout: () {})
        .whenComplete(() => _learning.remove(userId));
  }

  /// Waits for the room, and for what it takes to write in it.
  Future<void> _arrive(Client client, String userId, String roomId) async {
    await _until(
      client,
      () => client.getRoomById(roomId)?.membership == Membership.join,
      _kArrivalPatience,
    );
    if (client.getRoomById(roomId)?.encrypted ?? false) {
      await _learnKeys(client, userId);
    }
  }

  /// Files the room under direct messages, and waits for that to come back.
  Future<void> _mark(Client client, String userId, String roomId) {
    final marked = _marking.then((_) async {
      await Room(
        id: roomId,
        client: client,
      ).addToDirectChat(userId).timeout(_kAnswerPatience);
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
    if (typed.isNotEmpty) {
      // The room may have been found in the list and written in already.
      final there = drafts.forRoom(roomId);
      drafts.set(roomId, there.isEmpty ? typed : '$there\n$typed');
    }
    drafts.clear(id);
    if (_typingIn == id && !ref.read(visibleRoomIdsProvider).contains(roomId)) {
      _focusNext = roomId;
    }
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
