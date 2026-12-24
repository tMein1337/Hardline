// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../../core/matrix/room_buckets.dart';
import '../../core/util/display_name.dart';
import '../rooms/room_list_item.dart';
import '../voice/matrix_rtc_membership.dart';
import 'search_index.dart';
import 'search_query.dart';
import '../../l10n/l10n.dart';

/// Most rooms, calls and people shown above the messages.
const kSearchJumpMax = 5;

/// Most messages shown.
const kSearchMessageMax = 50;

/// One row of the result list.
@immutable
sealed class SearchResult {
  const SearchResult();

  /// Unique within one result list.
  String get key;
}

class RoomResult extends SearchResult {
  const RoomResult(this.room);

  final RoomListItem room;

  @override
  String get key => 'room:${room.id}';
}

class CallResult extends SearchResult {
  const CallResult({required this.room, required this.people});

  final RoomListItem room;

  /// Display names of the people in the call.
  final List<String> people;

  @override
  String get key => 'call:${room.id}';
}

class PersonResult extends SearchResult {
  const PersonResult({
    required this.userId,
    required this.displayName,
    this.avatarMxc,
    this.directRoomId,
    this.call,
  });

  final String userId;
  final String displayName;
  final String? avatarMxc;

  /// The direct chat with them, if there is one.
  final String? directRoomId;

  /// The call they are in right now, in a room you share.
  final RoomListItem? call;

  @override
  String get key => 'person:$userId';
}

class MessageResult extends SearchResult {
  const MessageResult({
    required this.message,
    required this.snippet,
    required this.senderName,
    required this.roomName,
    required this.isDirect,
    this.isGroup = false,
    this.fromServer = false,
  });

  final IndexedMessage message;

  /// The body with the hits between [kHitStart] and [kHitEnd].
  final String snippet;
  final String senderName;
  final String roomName;
  final bool isDirect;
  final bool isGroup;

  /// Where it was written, as the results name it.
  String get place => isDirect
      ? l10n.dmRoomName(roomName)
      : isGroup
      ? roomName
      : '#$roomName';

  /// Found by the homeserver, not the index on this computer.
  final bool fromServer;

  @override
  String get key => 'msg:${message.eventId}';
}

/// What one search found, in the order it is listed.
@immutable
class SearchOutcome {
  const SearchOutcome({
    this.rooms = const [],
    this.calls = const [],
    this.people = const [],
    this.messages = const [],
  });

  static const empty = SearchOutcome();

  final List<RoomResult> rooms;
  final List<CallResult> calls;
  final List<PersonResult> people;
  final List<MessageResult> messages;

  List<SearchResult> get all => [...rooms, ...calls, ...people, ...messages];

  bool get isEmpty =>
      rooms.isEmpty && calls.isEmpty && people.isEmpty && messages.isEmpty;
}

/// The rooms [scope] searches, narrowed by an `in:` filter.
Set<String> roomsInScope(
  Client client,
  SearchQuery query,
  SearchScope scope,
  String? currentRoomId,
) {
  final rooms = joinedRoomsById(client).values.where((room) {
    if (room.isSpace) return false;
    return switch (scope) {
      SearchScope.everywhere => true,
      SearchScope.room => room.id == currentRoomId,
      SearchScope.rooms => !isPeopleChat(room),
      SearchScope.dms => isPeopleChat(room),
    };
  });
  final inRoom = query.filter<InFilter>()?.room.toLowerCase();
  return {
    for (final room in rooms)
      if (inRoom == null || _nameOf(room).toLowerCase().contains(inRoom))
        room.id,
  };
}

/// The people a `from:` filter means: an exact user id, or everyone whose
/// name in a shared room contains it. Null when there is no such filter.
Set<String>? sendersOf(Client client, SearchQuery query) {
  final from = query.filter<FromFilter>()?.who;
  if (from == null) return null;
  if (from.startsWith('@') && from.contains(':')) return {from};
  final needle = from.toLowerCase().replaceFirst('@', '');
  final ids = <String>{};
  if (client.userID case final me? when from.toLowerCase() == 'me') ids.add(me);
  for (final room in joinedRoomsById(client).values) {
    for (final user in room.getParticipants()) {
      if (user.id.toLowerCase().contains(needle) ||
          (user.displayName?.toLowerCase().contains(needle) ?? false)) {
        ids.add(user.id);
      }
    }
  }
  return ids;
}

/// Rooms, calls and people whose names match — the part of a search that
/// needs no index, because it is all in memory.
///
/// Only with words and without filters, and not when searching one room:
/// a filter says the person is looking for a message.
///
/// Best matches first: a name that starts with what was typed, then one with
/// a word that does, then the rest; among equals, the room opened most
/// recently ([recent], newest first) wins.
SearchOutcome searchJumpTargets(
  Client client,
  SearchQuery query,
  SearchScope scope, {
  List<String> recent = const [],
}) {
  final needle = query.text.trim().toLowerCase();
  if (needle.isEmpty || query.filters.isNotEmpty) return SearchOutcome.empty;
  if (scope == SearchScope.room) return SearchOutcome.empty;
  bool matches(String? text) => text?.toLowerCase().contains(needle) ?? false;

  final joined = joinedRoomsById(client).values.where((r) => !r.isSpace);

  final calls = <CallResult>[];
  final callOf = <String, RoomListItem>{};
  for (final room in joined) {
    final members = liveMembershipsOf(room).map((m) => m.userId).toSet();
    if (members.isEmpty) continue;
    final item = RoomListItem.from(room);
    for (final id in members) {
      callOf.putIfAbsent(id, () => item);
    }
    final names = [
      for (final id in members)
        displaySafeName(
          room.unsafeGetUserFromMemoryOrFallback(id).calcDisplayname(),
        ),
    ];
    if (matches(_nameOf(room)) || names.any(matches)) {
      calls.add(CallResult(room: item, people: names));
    }
  }

  final people = <String, PersonResult>{};
  final me = client.userID;
  for (final room in joined) {
    for (final user in room.getParticipants()) {
      if (user.id == me || people.containsKey(user.id)) continue;
      if (user.membership != Membership.join) continue;
      final name = displaySafeName(user.calcDisplayname());
      if (!matches(name) && !matches(user.id)) continue;
      final directRoomId = client.getDirectChatFromUserId(user.id);
      if (scope == SearchScope.dms && directRoomId == null) continue;
      people[user.id] = PersonResult(
        userId: user.id,
        displayName: name,
        avatarMxc: user.avatarUrl?.toString(),
        directRoomId: directRoomId,
        call: callOf[user.id],
      );
    }
  }

  final rooms = rankedByMatch(
    [
      for (final room in joined)
        // A direct chat is found by its person above.
        if (!room.isDirectChat &&
            switch (scope) {
              // One called by its members must not come before the direct chat
              // with the member who was typed.
              SearchScope.dms =>
                isGroupChat(room) &&
                    (room.name.isNotEmpty ||
                        !room.getParticipants().any(
                          (user) => people.containsKey(user.id),
                        )),
              SearchScope.rooms => !isGroupChat(room),
              _ => true,
            } &&
            matches(_nameOf(room)))
          RoomResult(RoomListItem.from(room)),
    ],
    needle,
    recent,
    nameOf: (r) => r.room.name,
    roomOf: (r) => r.room.id,
  ).take(kSearchJumpMax).toList();

  return SearchOutcome(
    rooms: rooms,
    calls: scope == SearchScope.dms
        ? const []
        : calls.take(kSearchJumpMax).toList(),
    people: rankedByMatch(
      people.values.toList(),
      needle,
      recent,
      nameOf: (p) => p.displayName,
      roomOf: (p) => p.directRoomId,
    ).take(kSearchJumpMax).toList(),
  );
}

/// [items] sorted for a jump: names starting with [needle] first, then names
/// with a word starting with it, then the rest; within each, the ones whose
/// room comes earliest in [recent]. Otherwise in the order given.
List<T> rankedByMatch<T>(
  List<T> items,
  String needle,
  List<String> recent, {
  required String Function(T) nameOf,
  required String? Function(T) roomOf,
}) {
  int match(T item) {
    final name = nameOf(item).toLowerCase();
    if (name.startsWith(needle)) return 0;
    if (name.split(RegExp(r'[\s\-_.#:]+')).any((w) => w.startsWith(needle))) {
      return 1;
    }
    return 2;
  }

  int recency(T item) {
    final at = recent.indexOf(roomOf(item) ?? '');
    return at < 0 ? recent.length : at;
  }

  final keyed =
      [
        for (final (i, item) in items.indexed)
          (match(item), recency(item), i, item),
      ]..sort((a, b) {
        final byMatch = a.$1.compareTo(b.$1);
        if (byMatch != 0) return byMatch;
        final byRecency = a.$2.compareTo(b.$2);
        return byRecency != 0 ? byRecency : a.$3.compareTo(b.$3);
      });
  return [for (final entry in keyed) entry.$4];
}

/// How many rooms the search card lists before anything is typed.
const kRecentRoomsShown = 8;

/// The rooms opened most recently, for the search card with nothing typed in
/// it: Ctrl+K then Enter goes back to the room before this one.
///
/// [recent] is newest first. The open room is left out, and so is anything
/// [scope] does not cover.
List<RoomResult> recentRoomResults(
  Client client,
  List<String> recent,
  SearchScope scope,
  String? currentRoomId,
) {
  if (scope == SearchScope.room) return const [];
  return [
    for (final id in recent)
      if (id != currentRoomId)
        if (client.getRoomById(id) case final room?
            when room.membership == Membership.join &&
                !room.isSpace &&
                switch (scope) {
                  SearchScope.rooms => !isPeopleChat(room),
                  SearchScope.dms => isPeopleChat(room),
                  _ => true,
                })
          RoomResult(RoomListItem.from(room)),
  ].take(kRecentRoomsShown).toList();
}

/// The index's hits as rows, newest first.
List<MessageResult> messageResults(Client client, Iterable<IndexHit> hits) => [
  for (final hit in hits)
    if (client.getRoomById(hit.message.roomId) case final room?)
      MessageResult(
        message: hit.message,
        snippet: hit.snippet,
        senderName: displaySafeName(
          room
              .unsafeGetUserFromMemoryOrFallback(hit.message.senderId)
              .calcDisplayname(),
        ),
        roomName: _nameOf(room),
        isDirect: room.isDirectChat,
        isGroup: isGroupChat(room),
      ),
];

/// Asks the homeserver about the unencrypted rooms in [roomIds].
///
/// The index only has what this computer has seen; the server has the whole
/// history of rooms it can read. Encrypted rooms are left out, since the
/// server cannot read those and would only answer with nothing.
Future<List<MessageResult>> searchServer(
  Client client,
  SearchQuery query,
  Set<String> roomIds, {
  Set<String>? senderIds,
}) async {
  final words = query.words;
  if (words.isEmpty) return const [];
  final rooms = [
    for (final id in roomIds)
      if (client.getRoomById(id) case final room? when !room.encrypted) id,
  ];
  if (rooms.isEmpty) return const [];
  final response = await client.search(
    Categories(
      roomEvents: RoomEventsCriteria(
        searchTerm: words.join(' '),
        orderBy: SearchOrder.recent,
        filter: SearchFilter(
          rooms: rooms,
          senders: senderIds?.toList(),
          limit: kSearchMessageMax,
        ),
      ),
    ),
  );
  final results = response.searchCategories.roomEvents?.results ?? const [];
  final hits = <IndexHit>[];
  for (final result in results) {
    final event = result.result;
    if (event == null) continue;
    final room = client.getRoomById(event.roomId ?? '');
    if (room == null) continue;
    final message = IndexedMessage.fromEvent(
      Event.fromMatrixEvent(event, room),
    );
    if (message == null) continue;
    if (!_passes(message, query)) continue;
    hits.add(
      IndexHit(message: message, snippet: markWords(message.body, words)),
    );
  }
  return [
    for (final r in messageResults(client, hits))
      MessageResult(
        message: r.message,
        snippet: r.snippet,
        senderName: r.senderName,
        roomName: r.roomName,
        isDirect: r.isDirect,
        isGroup: r.isGroup,
        fromServer: true,
      ),
  ];
}

/// The `has:` and date filters, for hits the index did not filter itself.
bool _passes(IndexedMessage message, SearchQuery query) {
  if (query.filter<HasFilter>()?.has case final has?) {
    final ok = switch (has) {
      SearchHas.image => message.kind == IndexedKind.image,
      SearchHas.video => message.kind == IndexedKind.video,
      SearchHas.file => message.kind == IndexedKind.file,
      SearchHas.link => message.hasLink,
    };
    if (!ok) return false;
  }
  for (final date in query.filters.whereType<DateFilter>()) {
    if (date.before && message.timestamp >= date.bound) return false;
    if (!date.before && message.timestamp < date.bound) return false;
  }
  return true;
}

/// [text] with every word that starts like one of [words] marked.
String markWords(String text, List<String> words) {
  // The body may carry the markers itself; only ours may mark anything.
  final clean = stripHitMarkers(text);
  if (words.isEmpty) return clean;
  final pattern = RegExp(
    words.map((w) => '\\b${RegExp.escape(w)}\\w*').join('|'),
    caseSensitive: false,
    unicode: true,
  );
  return clean.replaceAllMapped(pattern, (m) => '$kHitStart${m[0]}$kHitEnd');
}

/// Joins two message lists, newest first, each event once.
List<MessageResult> mergeMessages(
  List<MessageResult> local,
  List<MessageResult> server,
) {
  final seen = <String>{};
  final all = [...local, ...server]
    ..sort((a, b) => b.message.timestamp.compareTo(a.message.timestamp));
  return [
    for (final r in all)
      if (seen.add(r.message.eventId)) r,
  ].take(kSearchMessageMax).toList();
}

String _nameOf(Room room) => displaySafeName(room.shownName());
