// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/storage/hardline_store.dart';
import 'search_index.dart';
import 'search_prefs.dart';

/// The index of the signed-in account, or null when its store has none (a
/// test client, or a store that is not ours).
final searchIndexProvider = FutureProvider<SearchIndex?>((ref) async {
  final database = ref.watch(clientProvider).database;
  if (database is! HardlineStore) return null;
  return SearchIndex.open(database.connection);
});

/// How the index is doing, for the settings page and the search card.
@immutable
class IndexerState {
  const IndexerState({
    required this.enabled,
    required this.available,
    this.messages = 0,
    this.rooms = 0,
  });

  /// The switch in settings.
  final bool enabled;

  /// Whether this account has an index at all.
  final bool available;
  final int messages;
  final int rooms;
}

/// Adds messages to the index as they arrive, and what the store already
/// holds when it starts.
///
/// Kept alive by `BackgroundWorkers`, like the activity log, so it collects
/// while no search is open.
class SearchIndexer extends Notifier<IndexerState> {
  final List<Event> _pending = [];

  /// Rooms whose whole store is in the index this run, not only the
  /// [backfillPerRoom] newest messages.
  final Set<String> _storeIndexed = {};
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _flush;
  SearchIndex? _index;

  /// Counts builds and disposals. Work started by one build carries its
  /// number and stops at the next await once it no longer matches: a
  /// rebuild (switch turned off, other account) must not let the old run go
  /// on writing, least of all one client's messages into another's index.
  int _generation = 0;

  bool _live(int generation) => generation == _generation;

  /// How many messages per room the start-up pass takes from the store.
  static const backfillPerRoom = 500;

  @override
  IndexerState build() {
    final enabled = ref.watch(searchIndexEnabledProvider);
    final client = ref.watch(clientProvider);
    final available = client.database is HardlineStore;

    final generation = ++_generation;
    _index = null;
    ref.onDispose(() {
      _generation++;
      _flush?.cancel();
      _flush = null;
      for (final s in _subscriptions) {
        unawaited(s.cancel());
      }
      _subscriptions.clear();
      _pending.clear();
      _storeIndexed.clear();
      _historyFrom.clear();
    });

    if (available) {
      unawaited(_start(client, enabled, generation));
    }
    return IndexerState(enabled: enabled, available: available);
  }

  Future<void> _start(Client client, bool enabled, int generation) async {
    final index = await ref.read(searchIndexProvider.future);
    if (!_live(generation) || index == null) return;
    _index = index;
    // A room that was left takes its messages with it, whether or not the
    // switch is on: what is no longer readable in the app should not stay
    // findable on disk.
    _subscriptions.add(
      client.onSync.stream.listen((update) {
        final left = update.rooms?.leave?.keys;
        if (left == null || left.isEmpty) return;
        unawaited(_removeRooms(index, left.toList(), generation));
      }),
    );
    await _refreshStats(index, generation);
    if (!enabled || !_live(generation)) return;

    void queue(Event event) => _queue(event, index, generation);
    _subscriptions
      ..add(client.onTimelineEvent.stream.listen(queue))
      ..add(client.onHistoryEvent.stream.listen(queue));
    await _backfill(client, index, generation);
  }

  /// What the store already has: the recent history of every joined room.
  Future<void> _backfill(
    Client client,
    SearchIndex index,
    int generation,
  ) async {
    final database = client.database;
    for (final room in client.rooms) {
      if (!_live(generation)) return;
      if (room.membership != Membership.join) continue;
      try {
        final events = await database.getEventList(
          room,
          limit: backfillPerRoom,
        );
        await _apply(events, index, generation);
      } catch (error) {
        // One room's history not loading is not a reason to skip the rest.
        debugPrint('search index: ${room.id}: $error');
      }
    }
    await _refreshStats(index, generation);
  }

  /// How many events one [loadOlder] asks the server for.
  static const historyPage = 250;

  /// Where [loadOlder] goes on in each room: the server's token for the
  /// page before the last one it indexed, or null at the start of the room.
  final Map<String, String?> _historyFrom = {};

  /// Indexes older messages of [room]: first everything the store holds
  /// beyond the start-up pass, then one page of history from the server.
  ///
  /// For the media tab, whose photos, files and links come from the index
  /// and so stop where the index does. Returns whether the room may have
  /// still older history; false once it has none, and when the index is off
  /// or not ours (nothing would be added, so asking again is pointless).
  ///
  /// Fetches the page itself instead of through `Room.requestHistory`: that
  /// would hand every event to the chat timeline open on the same room, which
  /// would then hold and draw thousands of messages nobody scrolled to.
  Future<bool> loadOlder(Room room) async {
    final index = _index;
    final generation = _generation;
    if (index == null || !state.enabled) return false;
    if (room.membership != Membership.join) return false;
    final client = room.client;
    if (_storeIndexed.add(room.id)) {
      final List<Event> stored;
      try {
        stored = await client.database.getEventList(room);
      } catch (_) {
        _storeIndexed.remove(room.id);
        rethrow;
      }
      await _apply(stored, index, generation);
      if (!_live(generation)) return false;
      // Older than the store holds: where the store's own history ends.
      _historyFrom[room.id] = room.prev_batch;
    }
    final from = _historyFrom[room.id];
    if (from == null) return false;
    final response = await client.getRoomEvents(
      room.id,
      Direction.b,
      from: from,
      limit: historyPage,
      filter: jsonEncode(StateFilter(lazyLoadMembers: true).toJson()),
    );
    if (!_live(generation)) return false;
    final encryption = client.encryption;
    final events = <Event>[];
    for (final raw in response.chunk) {
      var event = Event.fromMatrixEvent(raw, room);
      if (encryption != null && event.type == EventTypes.Encrypted) {
        event = await encryption.decryptRoomEvent(event);
      }
      events.add(event);
    }
    await _apply(events, index, generation);
    if (!_live(generation)) return false;
    await _refreshStats(index, generation);
    // No `end`: this was the oldest page.
    final next = response.chunk.isEmpty ? null : response.end;
    _historyFrom[room.id] = next;
    return next != null;
  }

  void _queue(Event event, SearchIndex index, int generation) {
    _pending.add(event);
    _flush ??= Timer(const Duration(milliseconds: 600), () async {
      _flush = null;
      final batch = List<Event>.of(_pending);
      _pending.clear();
      await _apply(batch, index, generation);
      await _refreshStats(index, generation);
    });
  }

  Future<void> _removeRooms(
    SearchIndex index,
    List<String> roomIds,
    int generation,
  ) async {
    for (final id in roomIds) {
      if (!_live(generation)) return;
      await index.removeRoom(id);
    }
    await _refreshStats(index, generation);
  }

  Future<void> _apply(
    List<Event> events,
    SearchIndex index,
    int generation,
  ) async {
    if (!_live(generation)) return;
    final rows = <IndexedMessage>[];
    final edits = <Event>[];
    final redacted = <String>[];
    for (final event in events) {
      if (event.type == EventTypes.Redaction) {
        if (event.redacts case final id?) redacted.add(id);
        continue;
      }
      if (event.relationshipType == RelationshipTypes.edit) {
        edits.add(event);
        continue;
      }
      // Events of a room just left can still arrive with the sync that
      // leaves it; they would come back right after the room was removed.
      if (event.room.membership != Membership.join) continue;
      if (IndexedMessage.fromEvent(event) case final row?) rows.add(row);
    }
    // Originals first: an edit or redaction often comes in the same batch
    // as the message it is about (always so in the backfill), and would
    // otherwise find nothing to change.
    await index.add(rows);
    for (final edit in edits) {
      if (!_live(generation)) return;
      final target = edit.relationshipEventId;
      final body = edit.content
          .tryGetMap<String, Object?>('m.new_content')
          ?.tryGet<String>('body');
      if (target == null || body == null) continue;
      await index.replaceBody(
        target,
        body,
        sender: edit.senderId,
        timestamp: edit.originServerTs.millisecondsSinceEpoch,
      );
    }
    for (final id in redacted) {
      if (!_live(generation)) return;
      await index.remove(id);
    }
  }

  Future<void> _refreshStats(SearchIndex index, int generation) async {
    if (!_live(generation)) return;
    final stats = await index.stats();
    if (!_live(generation)) return;
    state = IndexerState(
      enabled: state.enabled,
      available: state.available,
      messages: stats.messages,
      rooms: stats.rooms,
    );
  }

  /// Empties the index. New messages keep being added while the switch is on.
  Future<void> clear() async {
    final generation = _generation;
    final index = _index ?? await ref.read(searchIndexProvider.future);
    if (index == null) return;
    await index.clear();
    await _refreshStats(index, generation);
  }
}

final searchIndexerProvider = NotifierProvider<SearchIndexer, IndexerState>(
  SearchIndexer.new,
);

/// Indexes older messages of a room, see [SearchIndexer.loadOlder]; returns
/// whether there may be still older ones. Its own provider so a test can
/// stand in for the server.
final loadOlderMediaProvider = Provider<Future<bool> Function(String roomId)>((
  ref,
) {
  return (roomId) async {
    final room = ref.read(clientProvider).getRoomById(roomId);
    if (room == null) return false;
    return ref.read(searchIndexerProvider.notifier).loadOlder(room);
  };
});
