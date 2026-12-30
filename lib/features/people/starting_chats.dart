// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/util/display_name.dart';
import '../../l10n/l10n.dart';
import '../chat/composer_insert.dart';
import '../chat/composer_target.dart';
import '../chat/jump_answer.dart';
import '../chat/message_drafts.dart';
import '../common/notice.dart';
import '../shell/chat_windows.dart';
import '../shell/selection_providers.dart';
import '../shell/split_view.dart';
import 'encryption_down.dart';
import 'plain_chat.dart';
import 'starting_groups.dart';

/// How long the new room may take to come down sync before it counts as a
/// failure, to be tried again.
const _kArrivalPatience = Duration(seconds: 30);

/// How long to wait for the room to be filed under direct messages, so that it
/// does not show up among the other rooms first. The chat opens without, too.
const _kMarkPatience = Duration(seconds: 5);

/// How long a room made for a chat closed meanwhile is still expected. Later,
/// one with the same person may be another.
const _kLostPatience = Duration(minutes: 5);

/// How long to leave the homeserver alone when it could not be filed.
const _kMarkPause = Duration(seconds: 30);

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
    this.early,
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

  /// What looks like its room, before the homeserver has said so.
  final String? early;

  bool get failed => error != null;

  StartingChat _withoutRoom() =>
      StartingChat(userId: userId, name: name, avatarMxc: avatarMxc);

  StartingChat _with({String? roomId, Object? error}) => StartingChat(
    userId: userId,
    name: name,
    avatarMxc: avatarMxc,
    roomId: roomId ?? this.roomId,
    error: error,
    early: early,
  );

  StartingChat _withEarly(String? early) => StartingChat(
    userId: userId,
    name: name,
    avatarMxc: avatarMxc,
    roomId: roomId,
    error: error,
    early: early,
  );
}

/// One account being signed in. What was begun in it goes no further once it
/// is over, even when the next one has the same [client].
class _Session {
  _Session(this.client) : _me = client.userID;

  final Client client;
  final String? _me;

  bool get isOver => client.userID != _me;
}

/// What an account that is switched away from leaves behind.
class _Left {
  _Left(
    this.chats, {
    required this.making,
    required this.made,
    required this.invites,
    required this.roomsBefore,
    required this.filed,
    required this.unsure,
    required this.sealed,
  });

  final List<StartingChat> chats;
  final Map<String, Future<String>> making;
  final Map<String, String> made;
  final Map<String, String> invites;
  final Map<String, Set<String>> roomsBefore;
  final Map<String, String> filed;
  final Map<String, StartingChat> unsure;
  final Map<String, StartingChat> sealed;
  final typed = <String, String>{};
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

  /// The rooms the homeserver has not answered about yet, and those it has
  /// made: asking for another would leave the person with two invites.
  final _making = <String, Future<String>>{};
  final _made = <String, String>{};

  /// The invites joined on trying again, and who they are from. It may have
  /// worked with only the answer late or lost.
  final _invites = <String, String>{};

  /// How often the homeserver could not join them.
  final _refusals = <String, int>{};

  /// Who a call was asked for with, by what stands for the asking.
  final _calls = <String, Object>{};

  /// The rooms there were before one was first asked for, by person.
  final _roomsBefore = <String, Set<String>>{};

  /// Whom such a room was waited for in vain.
  final _waitedFor = <String>{};

  /// Since when the chat such a room was for is closed.
  final _closed = <String, DateTime>{};

  /// The rooms that are to be encrypted, or may be, and the chat they are for.
  /// Written in before the sync says so, a message would go out in the clear.
  final _unsure = <String, StartingChat>{};

  /// The chats an encrypted room was asked for, by person.
  final _sealed = <String, StartingChat>{};

  /// The ones of them nobody could be asked about: not asked again without
  /// being told to.
  final _unanswered = <String>{};

  /// The rooms encryption was not asked for. The homeserver may have added it.
  final _plain = <String>{};

  /// Whose direct chat a room is, until a sync says so as well.
  final _filed = <String, String>{};

  /// The ones of them the homeserver has not been told of, and when to try
  /// again.
  final _unfiled = <String, DateTime>{};

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// Told of the room of each person once it is there, see [made].
  final _waiting = <String, Completer<String?>>{};

  late _Session _session;

  /// What was left when another account was switched to, by account.
  final _kept = <String, _Left>{};

  /// The one after the other: each writes the whole list of direct chats.
  Future<void> _marking = Future.value();

  /// The chat whose text field has the focus.
  String? _typingIn;

  /// Where the cursor is in it.
  TextSelection Function()? _cursor;

  /// The room that takes the focus over from it, or a chat just opened.
  String? _focusNext;
  TextSelection? _cursorNext;

  @override
  List<StartingChat> build() {
    // Another account's chats are not this one's.
    final client = ref.watch(clientProvider);
    final before = stateOrNull;
    final last = before == null ? null : _session._me;
    final left = before == null
        ? null
        : _Left(
            before,
            making: {..._making},
            made: {..._made},
            invites: {..._invites},
            roomsBefore: {..._roomsBefore},
            filed: {..._filed},
            unsure: {..._unsure},
            sealed: {..._sealed},
          );
    if (last != null && left != null) _kept[last] = left;
    final syncs = client.onSync.stream.listen((_) => _settle(client));
    ref.onDispose(syncs.cancel);
    // Signing out of the last account keeps the client for the next one. The
    // state also changes when only a token is renewed.
    final logins = client.onLoginStateChanged.stream.listen((_) {
      if (_session.isOver) ref.invalidateSelf();
    }, onError: (_) {});
    ref.onDispose(logins.cancel);
    _session = _Session(client);
    // Nor is what was typed for them, and the stand-in ids are the same. It is
    // there again when that account is.
    final kept = _kept.remove(client.userID);
    scheduleMicrotask(() {
      if (!ref.mounted) return;
      final drafts = ref.read(messageDraftsProvider.notifier);
      final typed = drafts.takeStarting();
      left?.typed.addAll(typed);
      kept?.typed.forEach(drafts.set);
      // Nor is one left open, should the session have ended by itself.
      for (final id in {
        ...ref.read(selectedRoomIdsProvider).values,
        ?ref.read(splitViewProvider).roomId,
      }) {
        if (!isStartingChat(id) || state.any((chat) => chat.id == id)) continue;
        ref.read(splitViewProvider.notifier).replace(id, null);
      }
    });
    _running.clear();
    _became.clear();
    _learning.clear();
    _making.clear();
    _made.clear();
    _roomsBefore.clear();
    _waitedFor.clear();
    _closed.clear();
    _unsure.clear();
    _unanswered.clear();
    _plain.clear();
    _sealed.clear();
    _invites.clear();
    // A room may have been made or joined without its answer getting here.
    _making.addAll(kept?.making ?? const {});
    _invites.addAll(kept?.invites ?? const {});
    _made.addAll(kept?.made ?? const {});
    _unsure.addAll(kept?.unsure ?? const {});
    _sealed.addAll(kept?.sealed ?? const {});
    _roomsBefore.addAll(kept?.roomsBefore ?? const {});
    _refusals.clear();
    _calls.clear();
    _filed.clear();
    _unfiled.clear();
    // Not known whether it was written: to be on the safe side, once more.
    for (final MapEntry(key: roomId, value: userId)
        in (kept?.filed ?? const <String, String>{}).entries) {
      _filed[roomId] = userId;
      _unfiled[roomId] = clock();
    }
    _toldOf(null);
    _marking = Future.value();
    _typingIn = _focusNext = null;
    _cursor = _cursorNext = null;
    // What was under way ended with the account being left.
    return [
      for (final chat in kept?.chats ?? const <StartingChat>[])
        chat._with(error: chat.error ?? TimeoutException(null)),
    ];
  }

  /// Makes the direct chat with [userId], or goes on with one that failed.
  ///
  /// Answers its room id, or null when it did not work, which the chat itself
  /// then says. The chat is in the list as soon as this returns.
  Future<String?> start(String userId, {String? name, String? avatarMxc}) {
    if (_running[userId] case final running?) return running;
    // From an earlier chat with the same person.
    _became.remove(startingChatId(userId));
    _closed.remove(userId);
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
    return _running[userId] = _run(_session, chat);
  }

  Future<String?> _run(_Session session, StartingChat chat) async {
    final client = session.client;
    final userId = chat.userId;
    try {
      final before =
          _there(client, chat) ??
          await _invitedTo(client, userId) ??
          await _madeBefore(session, chat);
      if (_gone(session)) return null;
      final roomId = before ?? await _create(session, chat);
      if (_gone(session)) return null;
      _put(chat._with(roomId: roomId));
      await Future.wait([
        _mark(
          session,
          userId,
          roomId,
        ).timeout(_kMarkPatience, onTimeout: () {}),
        _arrive(client, userId, roomId),
      ]);
      if (_gone(session)) return null;
      _running.remove(userId);
      _handOver(chat.id, roomId);
      return roomId;
    } catch (error) {
      if (_gone(session)) return null;
      _running.remove(userId);
      if (_of(userId) case final now?) _put(now._with(error: error));
      // It may have worked all the same, with only the answer lost.
      _settle(client);
      return null;
    }
  }

  bool _gone(_Session session) =>
      !ref.mounted ||
      !identical(session, _session) ||
      session.isOver ||
      !identical(session.client, ref.read(clientProvider));

  /// Opens the chats that failed but are there after all: the room came later
  /// than expected, or was made from another device.
  void _settle(Client client) {
    _filed.removeWhere((roomId, userId) => _isFiled(client, userId, roomId));
    // Another invite to the same room is a new one.
    _refusals.removeWhere(
      (roomId, _) =>
          client.getRoomById(roomId)?.membership != Membership.invite,
    );
    _dropGroups(client);
    // Joined after its chat was closed.
    for (final MapEntry(key: roomId, value: userId) in [..._invites.entries]) {
      if (!_isIn(client, roomId) || _of(userId) != null) continue;
      _invites.remove(roomId);
      _markClosed(_session, userId, roomId);
    }
    final unsure = _unsure.length;
    _unsure.removeWhere((roomId, _) => _isEncryptedHere(client, roomId));
    _unanswered.removeWhere((roomId) => !_unsure.containsKey(roomId));
    if (_unsure.length != unsure) ref.notifyListeners();
    // Back in the list for as long as nobody is to write in the room.
    for (final MapEntry(key: roomId, value: chat) in _unsure.entries) {
      if (!_isIn(client, roomId) || _of(chat.userId) != null) continue;
      // Their chat goes on in another room, and would come back at every sync.
      if (_unanswered.contains(roomId) &&
          _usable(client, client.getDirectChatFromUserId(chat.userId))) {
        continue;
      }
      final error = chat.error ?? TimeoutException(null);
      state = [chat._with(roomId: roomId, error: error), ...state];
    }
    // The sync may bring a room before the homeserver has answered.
    for (final chat in [...state]) {
      final early = chat.roomId == null
          ? _joinedInvite(client, chat.userId) ??
                _earlyRoom(client, chat.userId)
          : null;
      if (chat.early != early) {
        _put(chat._withEarly(early));
      }
    }
    final now = clock();
    // Made after its chat was closed, with the answer lost.
    for (final userId in [..._roomsBefore.keys]) {
      final chat = _of(userId);
      if (chat != null &&
          (ref.read(visibleRoomIdsProvider).contains(chat.id) ||
              ref.read(messageDraftsProvider).containsKey(chat.id))) {
        // Opened again, or written in since.
        _closed.remove(userId);
      }
      if (chat != null && !_closed.containsKey(userId)) continue;
      final since = _closed[userId] ??= now;
      if (now.difference(since) > _kLostPatience) {
        _roomsBefore.remove(userId);
        _closed.remove(userId);
        if (chat != null) {
          ref.read(splitViewProvider.notifier).replace(chat.id, null);
          _remove(chat.id);
        }
        continue;
      }
      if (chat != null) continue;
      if (_sealed[userId] case final asked?) {
        final early = _earlyRoom(client, userId);
        if (early != null && !_isEncryptedHere(client, early)) {
          final error = asked.error ?? TimeoutException(null);
          state = [asked._with(error: error)._withEarly(early), ...state];
          continue;
        }
      }
      if (_lostRoom(client, userId) case final roomId?) {
        _roomsBefore.remove(userId);
        _closed.remove(userId);
        _markClosed(_session, userId, roomId);
      }
    }
    for (final MapEntry(key: roomId, value: due) in [..._unfiled.entries]) {
      if (now.isBefore(due) || !_isIn(client, roomId)) continue;
      _unfiled.remove(roomId);
      if (_filed[roomId] case final userId?) {
        unawaited(_mark(_session, userId, roomId));
      }
    }
    for (final chat in state.where((chat) => chat.failed).toList()) {
      final there = _there(client, chat);
      if (there == null) continue;
      // Would only fail the same way, and hide that it did.
      if (_unanswered.contains(there)) continue;
      _put(chat._with(roomId: there, error: chat.error));
      unawaited(start(chat.userId));
    }
  }

  /// The room for [chat] that we are in already, wherever it is from.
  String? _there(Client client, StartingChat chat) => [
    // Not asked about yet, which only going on with it does.
    if (_unsure.containsKey(chat.roomId) && !_unanswered.contains(chat.roomId))
      chat.roomId,
    client.getDirectChatFromUserId(chat.userId),
    chat.roomId,
    for (final MapEntry(key: roomId, value: userId) in _invites.entries)
      if (userId == chat.userId) roomId,
    _lostRoom(client, chat.userId),
  ].nonNulls.where((roomId) => _isIn(client, roomId)).firstOrNull;

  /// The direct chat [userId] has asked for meanwhile, joined.
  ///
  /// The invite may be dead, but no answer tells that from a homeserver that is
  /// out of reach for now. So it is tried twice, and after that the chat goes
  /// on without the invite, which stays in the list for the person to decide.
  Future<String?> _invitedTo(Client client, String userId) async {
    final roomId = client.getDirectChatFromUserId(userId);
    if (roomId == null || _isIn(client, roomId)) return roomId;
    if ((_refusals[roomId] ?? 0) > 1) return null;
    _invites[roomId] = userId;
    try {
      await client.joinRoom(roomId).timeout(_kCreatePatience);
    } catch (error) {
      // Not when we are known to be out of reach, or were only told to wait.
      // A timeout counts, though it may be ours: it is also all there is to
      // see of an invite from a server that is gone, and with that no chat
      // could ever be started, which is worse than having two.
      final answered = switch (error) {
        MatrixException(:final error) => error != MatrixError.M_LIMIT_EXCEEDED,
        TimeoutException() => true,
        // Such as the page of a proxy whose homeserver is down.
        _ => false,
      };
      if (answered) _refusals.update(roomId, (n) => n + 1, ifAbsent: () => 1);
      rethrow;
    }
    await _until(client, () => _isIn(client, roomId), _kArrivalPatience);
    _dropGroups(client);
    return _invites.containsKey(roomId) ? roomId : null;
  }

  /// Some clients call the invite to a chat with several people a direct one,
  /// which only shows once it is joined. It is not the chat with one of them.
  void _dropGroups(Client client) => _invites.removeWhere((roomId, _) {
    final room = client.getRoomById(roomId);
    return room?.membership == Membership.join &&
        (_people(room!) > 2 || isGroupChat(room));
  });

  /// The room an earlier try has made for [chat], unless it was left.
  Future<String?> _madeBefore(_Session session, StartingChat chat) async {
    final client = session.client;
    final roomId = chat.roomId ?? _made[chat.userId];
    if (roomId == null) {
      // The answer may still come, which is what is waited for then.
      if (_making.containsKey(chat.userId)) return null;
      return _findLost(client, chat.userId);
    }
    if (_isIn(client, roomId)) return roomId;
    // Left, or not come down sync yet.
    final joined = await client.getJoinedRooms().timeout(_kAnswerPatience);
    if (joined.contains(roomId)) return roomId;
    if (_gone(session)) return null;
    _made.remove(chat.userId);
    _filed.remove(roomId);
    _put(chat._withoutRoom());
    return _findLost(client, chat.userId);
  }

  /// As [_lostRoom], but asks the homeserver for rooms the sync still owes.
  Future<String?> _findLost(Client client, String userId) async {
    final before = _roomsBefore[userId];
    if (before == null) return null;
    if (_lostRoom(client, userId) case final roomId?) return roomId;
    // It may still be at making the room when the connection just dropped.
    var owed = const <String>[];
    for (var asks = 0; asks < 3 && owed.isEmpty; asks++) {
      if (asks > 0) await Future<void>.delayed(const Duration(seconds: 2));
      final joined = await client.getJoinedRooms().timeout(_kAnswerPatience);
      owed = joined.where((id) => !before.contains(id)).toList();
    }
    try {
      await _until(
        client,
        () =>
            _lostRoom(client, userId) != null ||
            owed.every((id) => _isIn(client, id) && !_awaitsInvite(client, id)),
        _kArrivalPatience,
      );
    } on TimeoutException {
      // One of them may be it, so not a second one yet. But only once: it may
      // as well be a room the sync never brings.
      if (_lostRoom(client, userId) == null && _waitedFor.add(userId)) rethrow;
    }
    return _lostRoom(client, userId);
  }

  /// The room the homeserver has made for [userId] although its answer was
  /// lost, once it has come down sync.
  String? _lostRoom(Client client, String userId) {
    final before = _roomsBefore[userId];
    if (before == null) return null;
    for (final room in client.rooms) {
      if (before.contains(room.id) || !_isIn(client, room.id)) continue;
      final heroes = room.summary.mHeroes ?? const [];
      if (_mayBeOurs(room) && _people(room) == 2 && heroes.contains(userId)) {
        return room.id;
      }
    }
    return null;
  }

  /// The room [userId] has invited us to, once we are in it.
  String? _joinedInvite(Client client, String userId) => _invites.entries
      .where((entry) => entry.value == userId && _isIn(client, entry.key))
      .firstOrNull
      ?.key;

  /// What looks like the room being made for [userId].
  String? _earlyRoom(Client client, String userId) {
    final before = _roomsBefore[userId];
    if (before == null) return null;
    if (_lostRoom(client, userId) case final roomId?) return roomId;
    for (final room in client.rooms) {
      if (before.contains(room.id) || !_isIn(client, room.id)) continue;
      final other = room.directChatMatrixID ?? _filed[room.id];
      if (_awaitsInvite(client, room.id) &&
          (other == null || other == userId) &&
          !_became.containsValue(room.id) &&
          !_made.containsValue(room.id) &&
          state.every(
            (chat) =>
                chat.userId == userId ||
                chat.roomId != room.id && chat.early != room.id,
          ) &&
          (_making.containsKey(userId) || !room.encrypted)) {
        return room.id;
      }
    }
    return null;
  }

  /// Whether the room may be a lost one whose invite is still on its way.
  static bool _awaitsInvite(Client client, String roomId) {
    final room = client.getRoomById(roomId);
    return room != null && _mayBeOurs(room) && _people(room) < 2;
  }

  static bool _isOurs(Client client, String roomId) =>
      client.getRoomById(roomId)?.getState(EventTypes.RoomCreate)?.senderId ==
      client.userID;

  static bool _mayBeOurs(Room room) =>
      room.getState(EventTypes.RoomCreate)?.senderId == room.client.userID &&
      room.getState(EventTypes.RoomName) == null &&
      !room.isSpace &&
      // One is empty at first, and has its people invited one by one.
      !isGroupChat(room);

  /// By the summary: the SDK keeps the member events back until a room is
  /// opened.
  static int _people(Room room) =>
      (room.summary.mJoinedMemberCount ?? 0) +
      (room.summary.mInvitedMemberCount ?? 0);

  /// Whether we are in the room, and know whether it is encrypted.
  bool _usable(Client client, String? roomId) =>
      roomId != null &&
      _isIn(client, roomId) &&
      (!_unsure.containsKey(roomId) || _isEncryptedHere(client, roomId));

  static bool _isIn(Client client, String roomId) =>
      client.getRoomById(roomId)?.membership == Membership.join;

  /// As the SDK's `startDirectChat`, which also waits for everything a sync
  /// brings on, such as the device keys of everybody in all rooms.
  Future<String> _create(_Session session, StartingChat chat) async {
    final client = session.client;
    final userId = chat.userId;
    // The answer to an earlier try may have come during any wait.
    if (_made[userId] case final roomId?) return roomId;
    final waiting = _making[userId];
    final Future<String> made;
    if (waiting != null) {
      made = waiting;
    } else {
      final encrypt = await _canRead(client, userId).timeout(_kAnswerPatience);
      // Now: once signed out, no client can encrypt.
      final plain = encrypt
          ? null
          : client.encryptionEnabled
          ? PlainChatReason.person
          : PlainChatReason.build;
      // Another account by now, whose person was not to be invited.
      if (_gone(session)) throw StateError('The account was switched');
      if (_made[userId] case final roomId?) return roomId;
      if (encrypt) unawaited(_learnKeys(client, userId));
      final first = !_roomsBefore.containsKey(userId);
      if (first) _waitedFor.remove(userId);
      if (encrypt) {
        _sealed[userId] = chat._withoutRoom();
      } else {
        _sealed.remove(userId);
      }
      _roomsBefore[userId] ??= {for (final room in client.rooms) room.id};
      made = _making[userId] = client.createRoom(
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
      // Once answered there is no room to look for, unless an earlier try lost
      // its answer.
      void answered() {
        if (first && !_gone(session)) _roomsBefore.remove(userId);
      }

      made
          .then(
            (roomId) {
              answered();
              _madeRoom(session, chat, roomId, plain: plain);
            },
            onError: (Object error) {
              // With something wrong at the homeserver, it may be there.
              if (error is MatrixException &&
                  error.error != MatrixError.M_UNKNOWN) {
                answered();
                // A room made elsewhere is not to be encrypted.
                if (first && !_gone(session)) _sealed.remove(userId);
              }
            },
          )
          .whenComplete(() {
            for (final making in [
              _making,
              for (final left in _kept.values) left.making,
            ]) {
              if (identical(making[userId], made)) making.remove(userId);
            }
          })
          .ignore();
    }
    try {
      return await made.timeout(_kCreatePatience);
    } on TimeoutException {
      // Trying again waits for the same answer once more, then gives it up.
      if (waiting != null && identical(_making[userId], made)) {
        _making.remove(userId);
      }
      rethrow;
    }
  }

  void _madeRoom(
    _Session session,
    StartingChat asked,
    String roomId, {
    required PlainChatReason? plain,
  }) {
    final userId = asked.userId;
    if (!ref.mounted) return;
    if (plain != null) {
      _notePlain(
        session._me,
        roomId,
        plain,
        person: (userId: userId, name: asked.name),
      );
    }
    if (_gone(session)) {
      // For when the account it was made in is there again, or if it is.
      final left = _kept[session._me];
      final (made, unsure) = identical(session, _session)
          ? (_made, _unsure)
          : (left?.made, left?.unsure);
      if (made != null) {
        made[userId] = roomId;
        unsure?[roomId] = asked;
        return;
      }
      if (_gone(_session) || _session._me != session._me) return;
      session = _session;
    }
    // Found by the sync before this answer, it is open and was asked about.
    if (!wasStarting(roomId)) {
      _unsure[roomId] = asked;
      if (plain != null) _plain.add(roomId);
    }
    ref.notifyListeners();
    // An answer given up on that came after all, beside the next one.
    if (_made[userId] case final other? when other != roomId) {
      _markClosed(session, userId, other);
    }
    _made[userId] = roomId;
    // Too late for the first try: go on from here.
    if (_of(userId) case final chat? when chat.failed) {
      _put(chat._with(roomId: roomId, error: chat.error));
      unawaited(start(userId));
    } else if (_of(userId) == null) {
      _markClosed(session, userId, roomId);
      _settle(session.client);
    }
  }

  /// Files a room nobody waits for any more: it has the person invited, and is
  /// where the next chat with them goes on.
  void _markClosed(_Session session, String userId, String roomId) =>
      unawaited(_mark(session, userId, roomId));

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
    // The SDK swallows a failure, and would then encrypt for nobody. When even
    // that does not help, the chat is still worth more than none.
    Future<void> learn() async {
      for (var tries = 0; tries < 3 && !_known(client, userId); tries++) {
        if (tries > 0) await Future<void>.delayed(const Duration(seconds: 2));
        try {
          await client.updateUserDeviceKeys(additionalUsers: {userId});
        } catch (_) {}
      }
    }

    return _learning[userId] ??= learn()
        .timeout(_kAnswerPatience, onTimeout: () {})
        .whenComplete(() {
          // Not as an expression: it would wait for the future it returns.
          _learning.remove(userId);
        });
  }

  /// Waits for the room, and for what it takes to write in it.
  Future<void> _arrive(Client client, String userId, String roomId) async {
    final me = client.userID;
    await _until(client, () => _isIn(client, roomId), _kArrivalPatience);
    // The room is there before its state is. Written in now, a message would
    // go out in the clear.
    if (!_isEncryptedHere(client, roomId)) {
      try {
        // Also when it was not asked for: the homeserver may do it by itself.
        if (!await _isEncrypted(client, roomId)) {
          final wanted = _sealed.containsKey(userId) && _isOurs(client, roomId);
          if (!wanted || !await _encrypt(client, roomId)) {
            _unsure.remove(roomId);
            _notePlain(
              me,
              roomId,
              wanted ? PlainChatReason.homeserver : PlainChatReason.unknown,
            );
            ref.notifyListeners();
            return;
          }
        }
        await _until(
          client,
          () => _isEncryptedHere(client, roomId),
          _kArrivalPatience,
        );
      } catch (_) {
        // Nor tried again by itself, which would go on without a pause.
        if (_of(userId) case final chat?) _unsure[roomId] = chat;
        _unanswered.add(roomId);
        ref.notifyListeners();
        rethrow;
      }
    }
    // Without a device there is nothing to learn, unless that was a while ago.
    if (!_plain.remove(roomId)) await _learnKeys(client, userId);
  }

  /// Notes that the room is not encrypted, which its chat then says.
  void _notePlain(
    String? account,
    String roomId,
    PlainChatReason reason, {
    PlainChatPerson? person,
  }) {
    ref
        .read(plainChatsProvider.notifier)
        .add((account: account, roomId: roomId), reason, person: person);
  }

  /// Makes up for a homeserver that left the encryption out of the new room.
  /// False when it will not have it.
  static Future<bool> _encrypt(Client client, String roomId) async {
    try {
      await client
          .setRoomStateWithKey(roomId, EventTypes.Encryption, '', {
            'algorithm': Client.supportedGroupEncryptionAlgorithms.first,
          })
          .timeout(_kAnswerPatience);
      return true;
    } on MatrixException catch (error) {
      if (error.error == MatrixError.M_FORBIDDEN) return false;
      rethrow;
    }
  }

  static bool _isEncryptedHere(Client client, String roomId) =>
      client.getRoomById(roomId)?.encrypted ?? false;

  /// Whether the homeserver has the room encrypted. Assumed when it does not
  /// say.
  static Future<bool> _isEncrypted(Client client, String roomId) async {
    for (var tries = 0; tries < 3; tries++) {
      if (tries > 0) await Future<void>.delayed(const Duration(seconds: 2));
      try {
        await client
            .getRoomStateWithKey(roomId, EventTypes.Encryption, '')
            .timeout(_kAnswerPatience);
        return true;
      } on MatrixException catch (error) {
        if (error.error == MatrixError.M_NOT_FOUND) return false;
      } catch (_) {}
    }
    return true;
  }

  /// Files the room under direct messages, and waits for that to come back.
  /// Never fails: the chat can be used without, and it is tried again.
  Future<void> _mark(_Session session, String userId, String roomId) async {
    final client = session.client;
    _filed[roomId] = userId;
    await (_marking = _marking.then((_) async {
      if (_gone(session) || _isFiled(client, userId, roomId)) return;
      try {
        await _writeDirectChats(session);
      } catch (_) {
        if (_gone(session)) return;
        _unfiled[roomId] = clock().add(_kMarkPause);
      }
    }));
    if (_gone(session) || _unfiled.containsKey(roomId)) return;
    try {
      await _until(
        client,
        () => _isFiled(client, userId, roomId),
        _kMarkPatience,
      );
    } on TimeoutException {
      // The homeserver has it; the list follows when the sync does.
    }
  }

  /// The whole list is written, so what is in it comes from the homeserver:
  /// the one here may be old, or missing before the first sync.
  Future<void> _writeDirectChats(_Session session) async {
    final client = session.client;
    final chats = {...await _directChats(client).timeout(_kAnswerPatience)};
    if (_gone(session)) return;
    for (final MapEntry(key: roomId, value: userId) in _filed.entries) {
      final rooms = chats[userId];
      chats[userId] = {if (rooms is List) ...rooms, roomId}.toList();
    }
    await client
        .setAccountData(client.userID!, 'm.direct', chats)
        .timeout(_kAnswerPatience);
  }

  static Future<Map<String, Object?>> _directChats(Client client) async {
    try {
      return await client.getAccountData(client.userID!, 'm.direct');
    } on MatrixException catch (error) {
      if (error.error == MatrixError.M_NOT_FOUND) return const {};
      rethrow;
    }
  }

  static bool _isFiled(Client client, String userId, String roomId) =>
      client.directChats[userId]?.contains(roomId) ?? false;

  static Future<void> _until(
    Client client,
    bool Function() test,
    Duration patience,
  ) async {
    if (test()) return;
    await client.onSync.stream.firstWhere((_) => test()).timeout(patience);
  }

  void _handOver(String id, String roomId) {
    _sealed.removeWhere((userId, _) => startingChatId(userId) == id);
    final drafts = ref.read(messageDraftsProvider.notifier);
    final typed = drafts.forRoom(id);
    // Not counting the preview of the search, which is soon gone.
    final open =
        ref.read(visibleRoomIdsProvider).contains(roomId) ||
        ref.read(roomsInWindowsProvider).contains(roomId);
    final composing =
        open &&
        ref
            .read(liveComposersProvider)
            .all
            .any((composer) => composer.scope == roomId && !composer.closing);
    if (composing && (typed.isNotEmpty || _typingIn == id)) {
      // It may hold text the drafts do not know of.
      ref
          .read(composerInsertProvider.notifier)
          .insert(
            roomId,
            typed,
            unsent: true,
            cursor: _typingIn == id ? _cursor?.call() : null,
          );
    } else if (typed.isNotEmpty) {
      // The room may have been found in the list and written in already.
      final there = drafts.forRoom(roomId);
      drafts.set(roomId, there.isEmpty ? typed : '$there\n$typed');
    }
    drafts.clear(id);
    // Typing on in an edit left open there would change the old message.
    if (_typingIn == id &&
        !composing &&
        ref.read(composerTargetProvider(roomId)) is! EditTarget) {
      _focusNext = roomId;
      // Counted from the end: something may be above it by now.
      final below = drafts.forRoom(roomId).length - typed.length;
      if (_cursor?.call() case final cursor? when cursor.isValid) {
        _cursorNext = TextSelection(
          baseOffset: below + cursor.baseOffset,
          extentOffset: below + cursor.extentOffset,
        );
      }
    }
    _became[id] = roomId;
    _made.removeWhere((_, made) => made == roomId);
    _roomsBefore.removeWhere((userId, _) => startingChatId(userId) == id);
    _toldOf(roomId, id: id);
    ref.read(splitViewProvider.notifier).replace(id, roomId);
    _remove(id);
  }

  /// Takes back a chat that could not be made.
  void dismiss(StartingChat chat) {
    forgetCall(chat.userId);
    ref.read(messageDraftsProvider.notifier).clear(chat.id);
    ref.read(splitViewProvider.notifier).replace(chat.id, null);
    final client = ref.read(clientProvider);
    // Stays in the list: as an ordinary room, it could be written in.
    if (chat.roomId ?? chat.early case final roomId?
        when (roomId == chat.early || _unsure.containsKey(roomId)) &&
            _isIn(client, roomId) &&
            !_isEncryptedHere(client, roomId)) {
      // But not for good, when it is only taken for the room.
      if (chat.roomId == null) _closed[chat.userId] = clock();
      return;
    }
    _remove(chat.id);
    if (_roomsBefore.containsKey(chat.userId)) _closed[chat.userId] = clock();
    if (chat.roomId ?? _made[chat.userId] case final roomId?) {
      _markClosed(_session, chat.userId, roomId);
    }
  }

  /// The rooms nobody is to write in: those of the chats still being made, and
  /// any other that is to be encrypted but not known to be.
  Map<String, StartingChat> get heldBack {
    final client = ref.read(clientProvider);
    return {
      for (final MapEntry(key: roomId, value: chat) in _unsure.entries)
        if (!_isEncryptedHere(client, roomId)) roomId: chat,
      for (final chat in state) ?(chat.roomId ?? chat.early): chat,
    };
  }

  bool isStarting(String userId) => _running.containsKey(userId);

  /// The direct chat made for [userId] that the sync does not call one yet.
  String? justMade(String userId) {
    if (_of(userId) != null) return null;
    final client = ref.read(clientProvider);
    return _filed.keys
        .where((id) => _filed[id] == userId && _isIn(client, id))
        .firstOrNull;
  }

  /// The room of the chat with [userId] once it is there, also after a failure:
  /// late, or by trying again. Null when the chat is closed, or not being made.
  Future<String?> made(String userId) => _of(userId) == null
      ? Future.value()
      : (_waiting[startingChatId(userId)] ??= Completer()).future;

  /// Notes that a call with [userId] was asked for. The answer says later
  /// whether it still is: not once they were only written to.
  bool Function() askForCall(String userId) {
    final asked = _calls[userId] = Object();
    return () => identical(_calls[userId], asked);
  }

  /// Drops a call asked for with [userId], and has it wait no longer.
  void forgetCall(String userId) {
    _calls.remove(userId);
    _toldOf(null, id: startingChatId(userId));
  }

  /// Tells those waiting for the chat [id], or for any.
  void _toldOf(String? roomId, {String? id}) {
    for (final key in id == null ? _waiting.keys.toList() : [id]) {
      _waiting.remove(key)?.complete(roomId);
    }
  }

  /// The room the chat [id] has become, if it has.
  String? becameOf(String? id) => _became[id];

  /// Whether [roomId] is a room that one of these chats has become.
  bool wasStarting(String roomId) => _became.containsValue(roomId);

  /// Whether the chat [now] is still [before], perhaps as the room it has
  /// become since.
  bool isSame(String? before, String? now) =>
      now == before || now != null && becameOf(before) == now;

  /// Told by the text field of the chat [id], with a way to ask for its
  /// [cursor] while it has the focus.
  void typingIn(String id, {TextSelection Function()? cursor}) {
    if (cursor != null) {
      _typingIn = id;
      _cursor = cursor;
    } else if (_typingIn == id && _inFront) {
      _typingIn = null;
    }
  }

  /// Whether the app has the focus. Without, no field has, but the one that
  /// had it gets it back.
  static bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  /// How the text field of each chat on screen takes the focus.
  final _fields = <String, void Function({bool now})>{};

  /// Told by the text field of the chat [id] as it appears.
  void addField(String id, void Function({bool now}) focus) =>
      _fields[id] = focus;

  void removeField(String id, void Function({bool now}) focus) {
    if (_fields[id] == focus) _fields.remove(id);
  }

  /// Has the text field of the chat [id] take the focus, if it is on screen:
  /// after the next frame, or right [now].
  void focusNow(String id, {bool now = false}) => _fields[id]?.call(now: now);

  /// The same for a chat just opened, whose text field may be yet to come.
  void focusOpened(String id) =>
      _fields.containsKey(id) ? focusNow(id) : focusOnOpen(id);

  /// Has the text field of the chat [id] take the focus as it appears.
  void focusOnOpen(String id) {
    _focusNext = id;
    _cursorNext = null;
  }

  /// Whether the composer of [roomId] goes on where the text field of the
  /// chat it was before had the focus, or that chat was just opened.
  bool takesFocus(String roomId) => _focusNext == roomId;

  /// Where the cursor was, for the composer that [takesFocus].
  TextSelection? cursorIn(String roomId) =>
      takesFocus(roomId) ? _cursorNext : null;

  void focusTaken(String roomId) {
    if (_focusNext == roomId) {
      _focusNext = null;
      _cursorNext = null;
    }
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

/// The rooms of chats still being made. Nobody is to write in one yet: the
/// devices of the person may not be known, and it is listed as the chat.
final startingRoomsProvider = Provider<Map<String, StartingChat>>((ref) {
  ref.watch(startingChatsProvider);
  return ref.read(startingChatsProvider.notifier).heldBack;
});

/// The rooms nobody is to send or call in yet: those of [startingRoomsProvider]
/// and of new group chats not known to be encrypted.
final heldBackRoomsProvider = Provider<Set<String>>(
  (ref) => {
    ...ref.watch(startingRoomsProvider).keys,
    ...ref.watch(startingGroupRoomsProvider),
  },
);

/// Whether nobody is to send or call in [roomId]: not yet, see
/// [heldBackRoomsProvider], or because it could not be encrypted, see
/// [isEncryptionDown]. Says so as well.
bool isHeldBack(BuildContext context, String roomId, {bool calling = false}) {
  final providers = ProviderScope.containerOf(context, listen: false);
  if (!providers.read(heldBackRoomsProvider).contains(roomId)) {
    return isEncryptionDown(context, roomId, calling: calling);
  }
  Notices.maybeOf(context)?.info(l10n.startingChat);
  return true;
}

/// The chat being made that [id] stands for, if any.
final startingChatProvider = Provider.family<StartingChat?, String>(
  (ref, id) => isStartingChat(id)
      ? ref
            .watch(startingChatsProvider)
            .where((chat) => chat.id == id)
            .firstOrNull
      : null,
);
