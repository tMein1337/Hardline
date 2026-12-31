// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/hardline_client.dart';
import '../../core/matrix/key_backup.dart';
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
    this.historyResets = 0,
  });

  /// The switch in settings.
  final bool enabled;

  /// Whether this account has an index at all.
  final bool available;
  final int messages;
  final int rooms;

  /// Goes up whenever what [SearchIndexer.loadOlder] remembered about rooms
  /// was dropped (index cleared, room left, a gap in a room, a rebuild), so
  /// a caller that saw the start of a room knows to ask again.
  final int historyResets;
}

/// Adds messages to the index as they arrive, and what the store already
/// holds when it starts.
///
/// Kept alive by `BackgroundWorkers`, like the activity log, so it collects
/// while no search is open.
class SearchIndexer extends Notifier<IndexerState> {
  final List<Event> _pending = [];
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
    _resets++;
    _allResets++;
    ref.onDispose(() {
      _generation++;
      _flush?.cancel();
      _flush = null;
      for (final s in _subscriptions) {
        unawaited(s.cancel());
      }
      _subscriptions.clear();
      _pending.clear();
      for (final history in _histories.values) {
        history.dispose();
      }
      _histories.clear();
    });

    if (available) {
      unawaited(_start(client, enabled, generation));
    }
    return IndexerState(
      enabled: enabled,
      available: available,
      historyResets: _resets,
    );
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
        // A gap in a room's timeline: the store starts over after it, and
        // [loadOlder] fills it in before it goes on further back.
        update.rooms?.join?.forEach((id, room) {
          final timeline = room.timeline;
          final gap = timeline?.prevBatch;
          final history = _histories[id];
          if ((timeline?.limited ?? false) && gap != null && history != null) {
            // The newest message from before the gap: older than this
            // sync's own, which may be in the index already.
            final times = [
              for (final e in timeline!.events ?? const <MatrixEvent>[])
                e.originServerTs.millisecondsSinceEpoch,
            ];
            final below = times.isEmpty ? null : times.reduce(min);
            history.gaps.add((
              token: gap,
              before: index
                  .newest(id, below: below)
                  .catchError((Object _) => null),
            ));
            // So a tab that saw the start of the room asks again.
            _bumpEpochs([id]);
          }
        });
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
    if (client case final HardlineClient client) {
      _subscriptions.add(
        client.onEncryptionStarted.listen((_) {
          unawaited(_backfill(client, index, generation));
          // Their keys may have been there all along.
          for (final MapEntry(key: id, value: history) in _histories.entries) {
            final room = client.getRoomById(id);
            if (room == null) continue;
            for (final session in history.waiting.keys.toList()) {
              unawaited(_keyArrived(room, history, session, index, generation));
            }
          }
        }),
      );
    }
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
        await _apply(
          [for (final event in events) await _decryptStored(event)],
          index,
          generation,
        );
      } catch (error) {
        // One room's history not loading is not a reason to skip the rest.
        debugPrint('search index: ${room.id}: $error');
      }
    }
    await _refreshStats(index, generation);
  }

  /// How many events one [loadOlder] asks the server for.
  static const historyPage = 250;

  /// How many stored events [loadOlder] reads at a time.
  static const storePage = 500;

  /// Most edits, and most undecryptable events, that
  /// [loadOlder] keeps per room to apply once what they need turns up.
  static const historyKeep = 5000;

  /// How far [loadOlder] got in each room this run.
  final Map<String, _RoomHistory> _histories = {};

  /// See [IndexerState.historyResets]: everything that dropped what
  /// [loadOlder] knew, and per room the part of it about that room.
  ///
  /// Static: Riverpod makes a new notifier on every rebuild, and a rebuild
  /// (other account, switch toggled) is itself a reset that must not bring
  /// back a number the media tab saw before.
  static int _resets = 0;
  static int _allResets = 0;
  static final Map<String, int> _roomResets = {};

  /// Changes whenever what [loadOlder] knew about [roomId] was dropped, or
  /// a gap gave it something newer to fill in.
  int historyEpoch(String roomId) =>
      _allResets * 1000003 + (_roomResets[roomId] ?? 0);

  /// Drops what [loadOlder] knew about [roomIds]: their next call starts
  /// over from the store.
  void _forgetHistory(Iterable<String> roomIds) {
    final dropped = <String>[];
    for (final id in roomIds) {
      final history = _histories.remove(id);
      if (history == null) continue;
      history.dispose();
      dropped.add(id);
    }
    _bumpEpochs(dropped);
  }

  void _bumpEpochs(List<String> roomIds) {
    if (roomIds.isEmpty) return;
    for (final id in roomIds) {
      _roomResets[id] = (_roomResets[id] ?? 0) + 1;
    }
    _resets++;
    state = IndexerState(
      enabled: state.enabled,
      available: state.available,
      messages: state.messages,
      rooms: state.rooms,
      historyResets: _resets,
    );
  }

  /// Indexes older messages of [room]: first everything the store holds
  /// beyond the start-up pass, then one page of history from the server.
  ///
  /// For the media tab, whose photos, files and links come from the index
  /// and so stop where the index does. Returns whether the room may have
  /// still older history, false at its start; null while the index is not
  /// ready or switched off, so the caller can try again once that changes.
  ///
  /// Fetches the page itself instead of through `Room.requestHistory`: that
  /// would hand every event to the chat timeline open on the same room, which
  /// would then hold and draw thousands of messages nobody scrolled to.
  Future<bool?> loadOlder(Room room) async {
    final index = _index;
    final generation = _generation;
    if (index == null || !state.enabled) return null;
    if (room.membership != Membership.join) return false;
    final history = _histories[room.id] ??= _RoomHistory();
    // One page at a time per room; a second caller shares the first's.
    return history.running ??= _loadOlder(
      room,
      history,
      index,
      generation,
    ).whenComplete(() => history.running = null);
  }

  Future<bool?> _loadOlder(
    Room room,
    _RoomHistory history,
    SearchIndex index,
    int generation,
  ) async {
    final client = room.client;
    // Before anything is decrypted, so no key that comes in meanwhile is
    // missed.
    _listenForKeys(room, history, index, generation);
    if (!history.storeIndexed) {
      final storeEnd = room.prev_batch;
      // In parts: a room the user scrolled far back in holds a lot. Until
      // a part comes back short, so messages arriving meanwhile (which push
      // the rest back) only make a part be read twice, never skipped.
      // Counted by the ids, since the events skip any the store lost the
      // body of.
      final database = client.database;
      for (var start = 0; ; start += storePage) {
        final ids = await database.getEventIdList(
          room,
          limit: start + storePage,
        );
        final stored = await database.getEventList(
          room,
          start: start,
          limit: storePage,
        );
        // Stored before its key came: the key may be in the store by now.
        final events = [for (final e in stored) await _decrypt(e)];
        if (!_current(room, history, generation)) return null;
        await _ingest(room, history, events, index, generation);
        if (!_current(room, history, generation)) return null;
        if (ids.length < start + storePage) break;
      }
      history.storeIndexed = true;
      final storeNow = room.prev_batch;
      if (storeNow != storeEnd && storeNow != null) {
        // A gap emptied the stored timeline meanwhile: paging back from it
        // passes the part of the store not read, and goes on from there.
        history
          ..from = storeNow
          ..gaps.removeWhere((g) => g.token == storeNow);
      } else {
        // Older than the store holds: where the store's own history ends.
        history.from = storeEnd;
      }
    }
    // A gap first: newer than everything paged so far.
    var gap = history.gaps.isEmpty ? null : history.gaps.last;
    if (gap != null && await gap.before == null) {
      // Nothing was indexed in the room before it, so nothing further back
      // either: paging back from the gap is the whole way back.
      if (!_current(room, history, generation)) return null;
      history
        ..gaps.remove(gap)
        ..from = gap.token;
      gap = null;
    }
    final from = gap?.token ?? history.from;
    if (from == null) return false;
    final response = await client.getRoomEvents(
      room.id,
      Direction.b,
      from: from,
      limit: historyPage,
      filter: jsonEncode(StateFilter(lazyLoadMembers: true).toJson()),
    );
    if (!_current(room, history, generation)) return null;
    final events = <Event>[];
    for (final raw in response.chunk) {
      events.add(await _decrypt(Event.fromMatrixEvent(raw, room)));
    }
    // Whether the page reaches back to before the gap: then it is closed.
    // By time, not by what is indexed: the chat may have indexed the
    // gap's newest messages already.
    final before = await gap?.before;
    // The page's oldest message, not any: one with a sender's clock behind
    // would end the gap too early.
    final closed =
        gap != null &&
        before != null &&
        events.isNotEmpty &&
        events.last.originServerTs.millisecondsSinceEpoch <= before;
    if (!_current(room, history, generation)) return null;
    await _ingest(room, history, events, index, generation);
    if (!_current(room, history, generation)) return null;
    // No `end`: this was the oldest page. An empty page with one is not the
    // start (the server may have left out a stretch the user cannot see);
    // only one that points back to itself would go round in circles.
    final next = response.end == from ? null : response.end;
    if (gap != null) {
      // By position: a newer gap may have been added meanwhile.
      final at = history.gaps.indexOf(gap);
      if (at >= 0) {
        if (closed || next == null) {
          history.gaps.removeAt(at);
        } else {
          history.gaps[at] = (token: next, before: gap.before);
        }
      }
      return true;
    }
    history.from = next;
    return next != null;
  }

  /// A photo or video [loadOlder] indexed from [roomId]'s history this run,
  /// so the media tab need not ask the server for it again.
  Event? historyEvent(String roomId, String eventId) =>
      _histories[roomId]?.media[eventId];

  /// Whether [history] is still the one kept for [room]: one that was
  /// dropped (index cleared, room left, a gap) must not write any more.
  bool _current(Room room, _RoomHistory history, int generation) =>
      _live(generation) && identical(_histories[room.id], history);

  /// Indexes [events] from [room]'s history and keeps what has to wait:
  /// edits of a message not indexed yet, events without a key. One at a
  /// time per room, since each reads and rewrites what is kept.
  Future<void> _ingest(
    Room room,
    _RoomHistory history,
    List<Event> events,
    SearchIndex index,
    int generation,
  ) {
    final run = history.ingesting.then(
      (_) => _ingestNow(room, history, events, index, generation),
    );
    history.ingesting = run.catchError((Object _) {});
    return run;
  }

  Future<void> _ingestNow(
    Room room,
    _RoomHistory history,
    List<Event> events,
    SearchIndex index,
    int generation,
  ) async {
    if (!_current(room, history, generation)) return;
    final edits = <Event>[];
    final locked = <Event>[];
    for (final event in events) {
      // Locked first: an edit without its key still shows its relation,
      // but not the new text, which only the key brings.
      if (event.type == EventTypes.Encrypted) {
        locked.add(event);
      } else if (event.relationshipType == RelationshipTypes.edit) {
        edits.add(event);
      }
    }
    for (final event in events) {
      final kind = IndexedMessage.fromEvent(event)?.kind;
      if (kind == IndexedKind.image || kind == IndexedKind.video) {
        history.media[event.eventId] = event;
      }
    }
    if (history.media.length > historyKeep) {
      final extra = history.media.keys
          .take(history.media.length - historyKeep)
          .toList();
      extra.forEach(history.media.remove);
    }
    // A redaction needs no keeping: the server sends the message it is
    // about already emptied, so there is nothing to find later.
    await _apply(events, index, generation);
    if (!_current(room, history, generation)) return;
    // Pages come newest first: an edit can arrive a page before the
    // message it is about. Kept until that message is indexed, then
    // applied once.
    final open = [...history.changes, ...edits];
    final present = await index.existing([
      for (final e in open) e.relationshipEventId ?? '',
    ]);
    if (!_current(room, history, generation)) return;
    history.changes
      ..clear()
      ..addAll([
        for (final e in open)
          if (!present.contains(e.relationshipEventId)) e,
      ]);
    _trim(history.changes);
    await _apply(
      [
        for (final e in open)
          if (present.contains(e.relationshipEventId)) e,
      ],
      index,
      generation,
    );
    for (final event in locked) {
      _waitForKey(history, event);
    }
    await _refreshStats(index, generation);
    // A key that came while this page was being decrypted.
    final encryption = room.client.encryption;
    if (encryption == null) return;
    // Once per session: a key that is there but still does not open the
    // events would otherwise send them round again and again.
    final arrived = [
      for (final session in history.waiting.keys)
        if (!history.retried.contains(session) &&
            encryption.keyManager.getInboundGroupSession(room.id, session) !=
                null)
          session,
    ];
    history.retried.addAll(arrived);
    for (final session in arrived) {
      unawaited(_keyArrived(room, history, session, index, generation));
    }
  }

  Future<Event> _decrypt(Event event) async {
    final encryption = event.room.client.encryption;
    if (encryption == null || event.type != EventTypes.Encrypted) return event;
    // Asks other devices for the key where it may, like the chat does.
    return encryption.decryptRoomEvent(event);
  }

  /// [event] decrypted, if it came while this app could not. Asks nobody for a
  /// missing key: this runs over every room at each start.
  Future<Event> _decryptStored(Event event) async {
    final session = event.content.tryGet<String>('session_id');
    if (session == null || !isUntried(event)) return event;
    final key = await event.room.client.encryption?.keyManager
        .loadInboundGroupSession(event.room.id, session);
    return key == null ? event : _decrypt(event);
  }

  void _listenForKeys(
    Room room,
    _RoomHistory history,
    SearchIndex index,
    int generation,
  ) {
    if (!room.encrypted) return;
    history.keys ??= room.onSessionKeyReceived.stream.listen(
      (session) =>
          unawaited(_keyArrived(room, history, session, index, generation)),
    );
  }

  /// Keeps [event], which could not be decrypted, until its key arrives
  /// (from key backup or another device), and indexes it then.
  void _waitForKey(_RoomHistory history, Event event) {
    final session = event.content.tryGet<String>('session_id');
    if (session == null || history.undecrypted >= historyKeep) return;
    (history.waiting[session] ??= []).add(event);
    history.undecrypted++;
  }

  Future<void> _keyArrived(
    Room room,
    _RoomHistory history,
    String session,
    SearchIndex index,
    int generation,
  ) async {
    final events = history.waiting.remove(session);
    if (events == null || !_current(room, history, generation)) return;
    history.undecrypted -= events.length;
    try {
      final decrypted = [for (final e in events) await _decrypt(e)];
      await _ingest(room, history, decrypted, index, generation);
    } catch (error) {
      // Nobody waits on this: say so rather than leave it unhandled.
      debugPrint('search index: ${room.id}: late key: $error');
    }
  }

  static void _trim(List<Event> list) {
    if (list.length > historyKeep) {
      list.removeRange(0, list.length - historyKeep);
    }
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
    _forgetHistory(roomIds);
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
      final content = edit.content.tryGetMap<String, Object?>('m.new_content');
      final body = content == null ? null : indexedBody(content);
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
      historyResets: _resets,
    );
  }

  /// Empties the index. New messages keep being added while the switch is on.
  Future<void> clear() async {
    final generation = _generation;
    final index = _index ?? await ref.read(searchIndexProvider.future);
    if (index == null) return;
    // First, so no page being indexed writes into the emptied index.
    _allResets++;
    _forgetHistory(_histories.keys.toList());
    await index.clear();
    await _refreshStats(index, generation);
  }
}

final searchIndexerProvider = NotifierProvider<SearchIndexer, IndexerState>(
  SearchIndexer.new,
);

/// A gap in a room's timeline: the token to page back from, and when the
/// newest message indexed before it was sent.
typedef _Gap = ({String token, Future<int?> before});

/// How far [SearchIndexer.loadOlder] got in one room.
class _RoomHistory {
  /// Whether the room's whole store is indexed, not only the
  /// [SearchIndexer.backfillPerRoom] newest messages.
  bool storeIndexed = false;

  /// The server's token for the next older page; null at the room's start.
  String? from;

  /// Gaps a limited sync left in the room since, newest last: where to go
  /// on filling each in. Filled in before [from] goes further back.
  final List<_Gap> gaps = [];

  /// The page being loaded.
  Future<bool?>? running;

  /// The last batch being indexed; the next one waits for it.
  Future<void> ingesting = Future<void>.value();

  /// Photos and videos indexed from history, by event id, oldest kept
  /// first out.
  final Map<String, Event> media = {};

  /// Edits from history whose message is not indexed yet.
  final List<Event> changes = [];

  /// Events that could not be decrypted yet, by megolm session.
  final Map<String, List<Event>> waiting = {};
  int undecrypted = 0;

  /// Sessions whose key was found already there after a page, and tried.
  final Set<String> retried = {};
  StreamSubscription<String>? keys;

  void dispose() {
    unawaited(keys?.cancel());
    keys = null;
    waiting.clear();
    media.clear();
  }
}

/// Indexes older messages of a room, see [SearchIndexer.loadOlder]: whether
/// there may be still older ones, or null while the index cannot take them.
/// Its own provider so a test can stand in for the server.
final loadOlderMediaProvider = Provider<Future<bool?> Function(String roomId)>((
  ref,
) {
  return (roomId) async {
    final room = ref.read(clientProvider).getRoomById(roomId);
    if (room == null) return false;
    return ref.read(searchIndexerProvider.notifier).loadOlder(room);
  };
});
