// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/storage/hardline_store.dart';
import '../../theme/app_layout.dart';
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
  final List<StreamSubscription<Event>> _subscriptions = [];
  Timer? _flush;
  SearchIndex? _index;
  bool _disposed = false;

  /// How many messages per room the start-up pass takes from the store.
  static const backfillPerRoom = 500;

  @override
  IndexerState build() {
    // Only the floating layouts can search, so only they index: the legacy
    // layout stays exactly as it was.
    final floating = ref.watch(layoutProvider.select((l) => l.isFloating));
    final enabled = ref.watch(searchIndexEnabledProvider) && floating;
    final client = ref.watch(clientProvider);
    final available = client.database is HardlineStore;

    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _flush?.cancel();
      for (final s in _subscriptions) {
        unawaited(s.cancel());
      }
      _subscriptions.clear();
      _pending.clear();
    });

    if (available) {
      unawaited(_start(client, enabled));
    }
    return IndexerState(enabled: enabled, available: available);
  }

  Future<void> _start(Client client, bool enabled) async {
    final index = await ref.read(searchIndexProvider.future);
    if (_disposed || index == null) return;
    _index = index;
    await _refreshStats();
    if (!enabled || _disposed) return;

    _subscriptions
      ..add(client.onTimelineEvent.stream.listen(_queue))
      ..add(client.onHistoryEvent.stream.listen(_queue));
    await _backfill(client);
  }

  /// What the store already has: the recent history of every joined room.
  Future<void> _backfill(Client client) async {
    final database = client.database;
    for (final room in client.rooms) {
      if (_disposed) return;
      if (room.membership != Membership.join) continue;
      try {
        final events = await database.getEventList(
          room,
          limit: backfillPerRoom,
        );
        await _apply(events);
      } catch (error) {
        // One room's history not loading is not a reason to skip the rest.
        debugPrint('search index: ${room.id}: $error');
      }
    }
    await _refreshStats();
  }

  void _queue(Event event) {
    _pending.add(event);
    _flush ??= Timer(const Duration(milliseconds: 600), () async {
      _flush = null;
      final batch = List<Event>.of(_pending);
      _pending.clear();
      await _apply(batch);
      await _refreshStats();
    });
  }

  Future<void> _apply(List<Event> events) async {
    final index = _index;
    if (index == null || _disposed) return;
    final rows = <IndexedMessage>[];
    for (final event in events) {
      if (event.type == EventTypes.Redaction) {
        if (event.redacts case final id?) await index.remove(id);
        continue;
      }
      if (event.relationshipType == RelationshipTypes.edit) {
        final target = event.relationshipEventId;
        final body = event.content
            .tryGetMap<String, Object?>('m.new_content')
            ?.tryGet<String>('body');
        if (target != null && body != null) {
          await index.replaceBody(target, body);
        }
        continue;
      }
      if (IndexedMessage.fromEvent(event) case final row?) rows.add(row);
    }
    await index.add(rows);
  }

  Future<void> _refreshStats() async {
    final index = _index;
    if (index == null || _disposed) return;
    final stats = await index.stats();
    if (_disposed) return;
    state = IndexerState(
      enabled: state.enabled,
      available: state.available,
      messages: stats.messages,
      rooms: stats.rooms,
    );
  }

  /// Empties the index. New messages keep being added while the switch is on.
  Future<void> clear() async {
    final index = _index ?? await ref.read(searchIndexProvider.future);
    if (index == null) return;
    await index.clear();
    await _refreshStats();
  }
}

final searchIndexerProvider = NotifierProvider<SearchIndexer, IndexerState>(
  SearchIndexer.new,
);
