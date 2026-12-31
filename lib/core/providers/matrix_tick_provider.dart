// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../matrix/hardline_client.dart';
import 'injected_providers.dart';

/// Coalescing window: events arriving closer together than this are merged.
const _debounceWindow = Duration(milliseconds: 120);

/// Longest we will hold an update back.
///
/// Not optional. A pure trailing debounce starves during an initial sync — the
/// stream never goes quiet for 120ms, the timer keeps getting reset, and the
/// room list stays empty for the whole sync.
const _maxWait = Duration(milliseconds: 500);

/// A meaningless, monotonically increasing integer that ticks whenever the
/// Matrix store may have changed.
///
/// This is the *only* place SDK streams feed Riverpod list data. Everything
/// else derives immutable snapshots from `client` and watches this counter to
/// know when to recompute. Two reasons for the indirection:
///
///  * `SyncUpdate` has no value equality, so surfacing it directly would make
///    every consumer rebuild on every sync. An `int` compares cheaply.
///  * Sync traffic is noisy — typing notifications, read receipts and presence
///    all arrive as syncs. Debouncing here means one recompute per burst
///    instead of one per event.
class MatrixTick extends Notifier<int> {
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _debounce;
  DateTime _lastEmit = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  int build() {
    final client = ref.watch(clientProvider);

    _subscriptions.addAll([
      client.onSync.stream.listen((_) => _schedule()),
      client.onRoomState.stream.listen((_) => _schedule()),
      client.onLoginStateChanged.stream.listen((_) => _schedule()),
    ]);

    ref.onDispose(() {
      _debounce?.cancel();
      for (final subscription in _subscriptions) {
        unawaited(subscription.cancel());
      }
      _subscriptions.clear();
    });

    return 0;
  }

  void _schedule() {
    // Max-wait: if we have been silent long enough, emit now rather than
    // adding latency to an isolated event.
    if (DateTime.now().difference(_lastEmit) > _maxWait) {
      _tick();
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(_debounceWindow, _tick);
  }

  /// Not while the rooms are only missing, as after ignoring somebody: a chat
  /// that is open would close as if it was left. The sync that brings them
  /// ticks again.
  void _tick() {
    final client = ref.read(clientProvider);
    if (client is HardlineClient && client.isLoadingAnew) return;
    _emit();
  }

  /// For a change that comes with no sync.
  void bump() => _emit();

  void _emit() {
    _debounce?.cancel();
    _debounce = null;
    _lastEmit = DateTime.now();
    state = state + 1;
  }
}

final matrixTickProvider = NotifierProvider<MatrixTick, int>(MatrixTick.new);

/// Counts how often all rooms were replaced, as ignoring somebody does. For
/// what holds on to a `Room`, or asked for something of one that was missing.
class RoomsLoadedAnew extends Notifier<int> {
  @override
  int build() {
    final client = ref.watch(clientProvider);
    if (client is HardlineClient) {
      final loaded = client.onLoadedAnew.listen((_) => state++);
      ref.onDispose(() => unawaited(loaded.cancel()));
    }
    return 0;
  }
}

final roomsLoadedAnewProvider = NotifierProvider<RoomsLoadedAnew, int>(
  RoomsLoadedAnew.new,
);
