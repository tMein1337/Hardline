// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' show ClientException;
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../../core/matrix/room_capabilities.dart';
import '../../core/matrix/space_children.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../core/util/display_name.dart';
import '../../core/util/snapshot_list.dart';
import '../spaces/space_list_provider.dart';
import 'room_members.dart';

/// Somebody asking to join a room or space, as their member event has it.
@immutable
class Knock {
  const Knock({
    required this.userId,
    required this.name,
    required this.avatarMxc,
    required this.reason,
    required this.askedAt,
    required this.changedAt,
  });

  /// Null when [event] is not somebody asking.
  static Knock? of(MatrixEvent event) {
    final userId = event.stateKey;
    if (userId == null || event.type != EventTypes.RoomMember) return null;
    final content = event.content;
    if (content.tryGet<String>('membership') != Membership.knock.name) {
      return null;
    }
    final reason = displaySafeName(
      content.tryGet<String>('reason'),
      fallback: '',
      maxLength: 300,
    );
    return Knock(
      userId: userId,
      name: displaySafeName(
        content.tryGet<String>('displayname') ?? '',
        fallback: userId,
      ),
      avatarMxc: content.tryGet<String>('avatar_url'),
      reason: reason.isEmpty ? null : reason,
      askedAt: event.originServerTs,
      changedAt: event.originServerTs,
    );
  }

  /// This, as a change to [earlier]: asked when that was.
  Knock changing(Knock earlier) => Knock(
    userId: userId,
    name: name,
    avatarMxc: avatarMxc,
    reason: reason,
    askedAt: earlier.askedAt,
    changedAt: changedAt,
  );

  /// Whether both come from the same event.
  bool isSame(Knock other) => changing(other) == other;

  final String userId;
  final String name;
  final String? avatarMxc;

  /// What they wrote with it, if anything.
  final String? reason;
  final DateTime askedAt;

  /// Later than [askedAt] once they changed their name or picture.
  final DateTime changedAt;

  @override
  bool operator ==(Object other) =>
      other is Knock &&
      userId == other.userId &&
      name == other.name &&
      avatarMxc == other.avatarMxc &&
      reason == other.reason &&
      askedAt == other.askedAt &&
      changedAt == other.changedAt;

  @override
  int get hashCode =>
      Object.hash(userId, name, avatarMxc, reason, askedAt, changedAt);
}

/// Whether this account can let people into [room]. Not into one that was
/// upgraded: nobody is there any more.
bool canAnswerRequests(Room room) => !room.isExtinct && canInvite(room);

/// Who is asking to join, by room and then by user id.
typedef Knocks = Map<String, Map<String, Knock>>;

/// Keeps track of who is asking to join any room this account may let people
/// into.
///
/// The rooms' own state does not answer that: the SDK keeps members out of a
/// room that has not been opened, and with lazy loading the homeserver leaves
/// out who asked before this client was there. So the ones waiting are asked
/// for once, from rooms where asking is possible, and sync says the rest.
class JoinRequestLog extends Notifier<Knocks> {
  late Client _client;

  /// Rooms to ask the homeserver about.
  final _queue = <String>{};
  bool _loading = false;

  /// Rooms the homeserver failed on, how often, and when to try again.
  final _failed = <String, ({int times, DateTime retry})>{};

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  /// The room being asked about, and whose membership sync changed meanwhile:
  /// that is newer than the answer.
  String? _asked;
  final _changed = <String>{};

  /// Rooms this account was in before the sync at hand. The first one of a
  /// room brings what is long past.
  final _joined = <String>{};

  /// Rooms whose waiting requests are known: one that turns up later is new.
  final _loaded = <String>{};

  /// Requests that came with an answer to [_load] and not with a sync. One
  /// made just now can come that way first, and is new when sync brings it.
  final _unsynced = <(String roomId, Knock knock)>{};

  /// Rooms where a sync left something out before the first answer about them,
  /// with the time from which on that may have happened.
  final _gaps = <String, DateTime?>{};

  DateTime? _lastSync;

  /// Whether the sync that catches up on the time before the start is through.
  bool _caughtUp = false;

  /// When the latest message of an earlier run was sent: what is newer than
  /// that may have happened since. One already announced after it may be so
  /// again, which is better than never.
  DateTime? _lastSeen;

  /// Counts the accounts this was built for, so that an answer for an earlier
  /// one is dropped.
  int _run = 0;

  final _arrivals = StreamController<(String roomId, Knock knock)>.broadcast();

  /// Requests as they come in, without those that were waiting already.
  Stream<(String roomId, Knock knock)> get arrivals => _arrivals.stream;

  @override
  Knocks build() {
    _client = ref.watch(clientProvider);
    _run++;
    _loading = false;
    _asked = null;
    _failed.clear();
    _loaded.clear();
    _unsynced.clear();
    _gaps.clear();
    _lastSeen = _client.rooms
        .map((room) => room.lastEvent?.originServerTs)
        .nonNulls
        // The server of whoever sent it may have the time wrong.
        .where((sent) => !sent.isAfter(now()))
        .fold(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    _queue
      ..clear()
      ..addAll([for (final room in _client.rooms) room.id]);
    _joined
      ..clear()
      ..addAll([
        for (final room in _client.rooms)
          if (room.membership == Membership.join) room.id,
      ]);
    _caughtUp = false;
    final listening = [
      _client.onSync.stream.listen((update) {
        // Without it, a page of history, which the SDK sends the same way.
        if (update.nextBatch.isNotEmpty) _onSync(update);
      }),
      // Both start over with the same client, and sync everything anew.
      _client.onLoginStateChanged.stream.listen((login) {
        if (login == LoginState.loggedOut) ref.invalidateSelf();
      }),
      _client.onCacheCleared.stream.listen((_) => ref.invalidateSelf()),
    ];
    ref.onDispose(() {
      for (final subscription in listening) {
        unawaited(subscription.cancel());
      }
    });
    scheduleMicrotask(_load);
    return const {};
  }

  /// Whether [event], which is somebody asking, is a request of its own and
  /// not a change to one, such as another name.
  ///
  /// [before] is the one on record, whose end this client may have missed;
  /// [unsynced] says that no sync brought it. With [allKnown], one that is not
  /// on record was not there before.
  static bool _asksAnew(
    MatrixEvent event,
    Knock knock,
    Knock? before, {
    required bool allKnown,
    bool unsynced = false,
  }) {
    final previous = _previous(event)?.tryGet<String>('membership');
    if (previous == Membership.knock.name) return before == null && allKnown;
    if (previous != null || before == null || unsynced) return true;
    // Not said, as homeservers may. Then it is a change if something changed.
    return knock.name == before.name && knock.avatarMxc == before.avatarMxc;
  }

  static Map<String, Object?>? _previous(MatrixEvent event) =>
      event.prevContent ??
      event.unsigned?.tryGetMap<String, Object?>('prev_content');

  void _onSync(SyncUpdate update) {
    final next = {...state};
    final arrived = <(String, Knock)>[];
    for (final MapEntry(key: roomId, value: room)
        in (update.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      final timeline = room.timeline?.events ?? const <MatrixEvent>[];
      final announce = !_joined.add(roomId);
      // What a gap left out is not in the sync.
      if (room.timeline?.limited ?? false) {
        _queue.add(roomId);
        if (announce && (!_caughtUp || !_loaded.contains(roomId))) {
          _gaps.putIfAbsent(
            roomId,
            // This clock and the server's need not agree.
            () => _caughtUp
                ? _lastSync?.subtract(const Duration(minutes: 15))
                : _lastSeen,
          );
        }
      }
      // The state is what changed in a gap before the timeline.
      for (final event in [...?room.state, ...timeline]) {
        switch (event.type) {
          case EventTypes.RoomJoinRules || EventTypes.RoomPowerLevels
              when event.stateKey != null:
            _queue.add(roomId);
          case EventTypes.RoomMember when event.stateKey != null:
            final userId = event.stateKey!;
            if (roomId == _asked) _changed.add(userId);
            final knock = Knock.of(event);
            final before = next[roomId]?[userId];
            final unsynced =
                before != null && _unsynced.remove((roomId, before));
            if (knock == null && before == null) continue;
            if (before != null && (knock?.isSame(before) ?? false)) {
              final renamed =
                  _previous(event)?['membership'] == Membership.knock.name;
              if (announce && unsynced && !renamed) {
                arrived.add((roomId, before));
              }
              continue;
            }
            next[roomId] = {...?next[roomId]}..remove(userId);
            final pending = arrived.length;
            arrived.removeWhere((a) => a.$1 == roomId && a.$2.userId == userId);
            final renamed = arrived.length < pending;
            if (knock == null) continue;
            final anew = _asksAnew(
              event,
              knock,
              before,
              allKnown: _loaded.contains(roomId),
              unsynced: unsynced,
            );
            next[roomId]![userId] = before == null || anew
                ? knock
                : knock.changing(before);
            if (renamed || announce && anew) arrived.add((roomId, knock));
        }
      }
    }
    for (final roomId in update.rooms?.leave?.keys ?? const <String>[]) {
      next.remove(roomId);
      _loaded.remove(roomId);
      _joined.remove(roomId);
    }
    _caughtUp = true;
    _lastSync = now();
    next.removeWhere((_, knocks) => knocks.isEmpty);
    _set(next);
    arrived.forEach(_arrivals.add);
    unawaited(_load());
  }

  void _set(Knocks next) {
    final same =
        next.length == state.length &&
        next.entries.every((e) => mapEquals(e.value, state[e.key]));
    if (!same) state = next;
  }

  /// Asks about the rooms in [_queue]. Without a connection the rest waits for
  /// the next sync, which is also when there is one again.
  Future<void> _load() async {
    if (_loading || !ref.mounted) return;
    _loading = true;
    final run = _run;
    // Not the field: that is another account's after a switch.
    final client = _client;
    bool stale() => !ref.mounted || run != _run;
    try {
      bool due(String roomId) =>
          !(_failed[roomId]?.retry.isAfter(now()) ?? false);
      while (true) {
        final roomId = _queue.where(due).firstOrNull;
        if (roomId == null) break;
        _queue.remove(roomId);
        final room = client.getRoomById(roomId);
        if (room == null || !canAnswerRequests(room)) continue;
        try {
          final asked = await _canBeAsked(room);
          if (stale()) return;
          if (!asked && !state.containsKey(roomId)) {
            continue;
          }
          _asked = roomId;
          _changed.clear();
          final events = await waitingOutLimits(
            () => client
                .getMembersByRoom(roomId, membership: Membership.knock)
                // The SDK waits for the start of an answer without end.
                .timeout(const Duration(minutes: 1)),
          );
          if (stale()) return;
          _failed.remove(roomId);
          final known = state[roomId] ?? const <String, Knock>{};
          final knocks = {
            for (final userId in _changed) userId: ?known[userId],
          };
          final found = <(String, Knock)>[];
          for (final event in events ?? const <MatrixEvent>[]) {
            final knock = Knock.of(event);
            if (knock == null || _changed.contains(knock.userId)) continue;
            final before = known[knock.userId];
            if (before != null && knock.isSame(before)) {
              knocks[knock.userId] = before;
            } else if (_asksAnew(event, knock, before, allKnown: true)) {
              knocks[knock.userId] = knock;
              found.add((roomId, knock));
            } else {
              knocks[knock.userId] = before == null
                  ? knock
                  : knock.changing(before);
            }
          }
          _set(
            {...state, roomId: knocks}
              ..removeWhere((_, knocks) => knocks.isEmpty),
          );
          // Added only now: before that, they were waiting already.
          _loaded.add(roomId)
              ? _unsynced.addAll(found)
              : found.forEach(_arrivals.add);
          if (_gaps.containsKey(roomId)) {
            final since = _gaps.remove(roomId);
            // No sync will bring these any more.
            final waiting = _unsynced.where((r) => r.$1 == roomId).toList();
            _unsynced.removeAll(waiting);
            for (final request in waiting) {
              if (knocks[request.$2.userId] == request.$2 &&
                  (since?.isBefore(request.$2.askedAt) ?? false)) {
                _arrivals.add(request);
              }
            }
          }
        } catch (error) {
          if (stale()) return;
          debugPrint('Could not load requests to join: $error');
          // A refusal is an answer; asking again gets the same one.
          if (error is MatrixException &&
              const {
                MatrixError.M_FORBIDDEN,
                MatrixError.M_NOT_FOUND,
              }.contains(error.error)) {
            continue;
          }
          _queue.add(roomId);
          final times = _failed[roomId]?.times ?? 0;
          _failed[roomId] = (
            times: times + 1,
            retry: now().add(
              Duration(
                milliseconds:
                    (error is MatrixException ? error.retryAfterMs : null) ??
                    10000 * (1 << min(times, 6)),
              ),
            ),
          );
          // No connection, for any room.
          if (error is ClientException || error is TimeoutException) return;
        } finally {
          if (!stale()) _asked = null;
        }
      }
    } finally {
      if (run == _run) _loading = false;
    }
  }

  /// Whether people can ask to join [room], or could until its join rule was
  /// last changed: they may still be waiting. A rule that came in before
  /// Hardline had the SDK read it at the start is only in the store.
  Future<bool> _canBeAsked(Room room) async {
    final event =
        room.getState(EventTypes.RoomJoinRules) ??
        (room.partial
            ? (await room.client.database.getUnimportantRoomEventStatesForRoom(
                const [],
                room,
              )).where((e) => e.type == EventTypes.RoomJoinRules).firstOrNull
            : null);
    return [event?.content, if (event is MatrixEvent) _previous(event)].any(
      (content) => const [
        'knock',
        'knock_restricted',
      ].contains(content?.tryGet<String>('join_rule')),
    );
  }
}

final joinRequestLogProvider = NotifierProvider<JoinRequestLog, Knocks>(
  JoinRequestLog.new,
);

/// A request to join that this account can answer.
@immutable
class JoinRequest {
  const JoinRequest({
    required this.roomId,
    required this.roomName,
    required this.knock,
    required this.canDecline,
  });

  final String roomId;
  final String roomName;
  final Knock knock;

  /// Letting somebody in takes the right to invite, turning them away the
  /// right to remove people.
  final bool canDecline;

  @override
  bool operator ==(Object other) =>
      other is JoinRequest &&
      roomId == other.roomId &&
      roomName == other.roomName &&
      knock == other.knock &&
      canDecline == other.canDecline;

  @override
  int get hashCode => Object.hash(roomId, roomName, knock, canDecline);
}

/// Every request this account can answer, longest waiting first: a new one then
/// takes no other's place under the pointer. Somebody ignored asks in vain.
final joinRequestsProvider = Provider<ListSnapshot<JoinRequest>>((ref) {
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  final knocks = ref.watch(joinRequestLogProvider);
  final ignored = client.ignoredUsers.toSet();
  return ListSnapshot(
    [
      for (final MapEntry(key: roomId, value: asking) in knocks.entries)
        if (client.getRoomById(roomId) case final room?
            when canAnswerRequests(room))
          for (final knock in asking.values)
            if (!ignored.contains(knock.userId))
              JoinRequest(
                roomId: roomId,
                roomName: displaySafeName(room.shownName(), fallback: roomId),
                knock: knock,
                canDecline:
                    room.canKick &&
                    room.getPowerLevelByUserId(knock.userId) <
                        room.ownPowerLevel,
              ),
    ]..sort((a, b) => a.knock.askedAt.compareTo(b.knock.askedAt)),
  );
});

/// How many requests wait for [roomId], a room or a space.
final joinRequestCountProvider = Provider.family<int, String>(
  (ref, roomId) => ref.watch(
    joinRequestsProvider.select(
      (requests) => requests.items.where((r) => r.roomId == roomId).length,
    ),
  ),
);

/// The joined spaces inside [spaceId], at any depth. Not below one for which
/// [stop] is true, nor that one.
Set<String> _spacesInside(
  Client client,
  String spaceId, {
  bool Function(String id)? stop,
}) {
  final inside = <String>{};
  void visit(String id) {
    final space = client.getRoomById(id);
    if (space == null) return;
    for (final childId in childRoomIdsOf(space)) {
      final child = client.getRoomById(childId);
      if (child == null ||
          !child.isSpace ||
          child.membership != Membership.join ||
          childId == spaceId ||
          (stop?.call(childId) ?? false) ||
          !inside.add(childId)) {
        continue;
      }
      visit(childId);
    }
  }

  visit(spaceId);
  return inside;
}

/// Requests to join [spaceId] or a space inside it.
bool Function(JoinRequest) requestsForSpace(Client client, String spaceId) {
  final ids = {spaceId, ..._spacesInside(client, spaceId)};
  return (request) => ids.contains(request.roomId);
}

/// How many requests the mark on a space stands for: to join it, or a space
/// inside it that has no entry of its own right now.
final spaceRequestCountProvider = Provider.family<int, String>((ref, spaceId) {
  final requests = ref.watch(joinRequestsProvider).items;
  if (requests.isEmpty) return 0;
  final client = ref.watch(clientProvider);
  final shown = {
    for (final space in ref.watch(spaceListProvider).items) space.id,
  };
  final ids = {
    spaceId,
    ..._spacesInside(client, spaceId, stop: shown.contains),
  };
  return requests.where((request) => ids.contains(request.roomId)).length;
});

/// The room or space whose request was opened from its notification, while
/// somebody asks to join it: its card shows then, also where the user had it
/// hidden.
class OpenedJoinRequest extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(clientProvider);
    ref.listen(joinRequestLogProvider, (_, knocks) {
      if (!knocks.containsKey(state)) state = null;
    });
    return null;
  }

  void open(String roomId) {
    if (ref.read(joinRequestLogProvider).containsKey(roomId)) state = roomId;
  }
}

final openedJoinRequestProvider = NotifierProvider<OpenedJoinRequest, String?>(
  OpenedJoinRequest.new,
);
