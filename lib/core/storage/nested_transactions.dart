// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart';

/// Lets a transaction that starts inside another one join it, instead of
/// throwing away what the outer one has written so far.
///
/// The SDK's stores collect a transaction's writes in one shared slot (the
/// IndexedDB write list in the browser, the sqlite batch on the desktop). A
/// transaction started while another is running in the same zone is let
/// through without waiting, as a nested one, but it still replaces that slot
/// with its own and clears it when it ends. The outer transaction then writes
/// the rest of its changes straight through and, at its very end, commits the
/// writes it had collected before. Those are older, so they overwrite the
/// newer ones.
///
/// It happens on every sync that brings a new message into a room where the
/// account's own member event is not loaded yet, typically a direct chat
/// joined from elsewhere. The push rules ask for the own display name, which
/// starts a fetch of that member event without awaiting it; the fetch stores
/// the answer in a transaction of its own, which lands while the sync's is
/// still writing the room. What the room's history keeps is then whatever
/// the sync had written when the fetch came back: in the browser often only
/// the first few events, or nothing at all, and the newest messages never
/// show up.
///
/// Here a transaction started inside a running one joins it: its work runs
/// at once, its writes go into the outer transaction's slot, and the outer
/// transaction waits for it before committing, so everything lands in one
/// commit, in order. Unlike a separate transaction it is not atomic on its
/// own: if it throws halfway, what it wrote before is committed with the
/// outer one. Its future completes when its own work ends, not at the
/// commit (a caller inside the outer work that awaited the commit would
/// wait for itself); if the outer transaction then fails, the joined writes
/// are lost with it, and a warning says so.
///
/// Only a transaction that is still running its work can be joined. Work
/// that was started inside one and outlives it (the fetch above usually
/// does) carries the zone along; when it opens a transaction later, it is
/// moved out of that zone, so that it waits for the lock and gets a commit
/// of its own like any other.
///
/// Joined writes are like the outer transaction's own: until the commit,
/// reads that go past the stores' caches (`getAllValues` in sqlite, a raw
/// query) do not see them yet.
///
/// The wait for joined work is bounded by [_joinedWorkLimit], so that joined
/// work that waits for something only the end of the outer transaction
/// would bring cannot hold the lock for good. Joined work that runs past it
/// is committed without; what it writes afterwards lands in whichever
/// transaction is collecting at the time, or directly, unordered, as
/// before this mixin. A warning marks when that happens. What joins in
/// practice, the member fetch, does no network work inside its transaction.
mixin JoinsNestedTransactions on MatrixSdkDatabase {
  /// Per store: with one key for all, a transaction of another store in
  /// between would hide this store's from [Zone.current].
  final _zoneKey = Object();

  static const _joinedWorkLimit = Duration(seconds: 10);

  /// The transaction that holds the store's lock and is still running its
  /// work, or null.
  _Running? _running;

  @override
  Future<void> transaction(Future<void> Function() action) {
    final outer = Zone.current[_zoneKey];
    final ours = outer is _Running;
    if (ours && identical(outer, _running)) {
      final joined = action();
      outer.joined.add(joined);
      outer.hadJoined = true;
      return joined;
    }
    final running = _Running();
    Future<void> run() => super
        .transaction(() async {
          _running = running;
          try {
            await runZoned(action, zoneValues: {_zoneKey: running});
          } finally {
            // Also when the work threw: what joined it must not go on writing
            // once the lock is free.
            await _awaitJoined(running);
            _running = null;
          }
        })
        .catchError((Object error, StackTrace stack) {
          if (running.hadJoined) {
            Logs().w('Store work that joined a failed transaction is lost');
          }
          Error.throwWithStackTrace(error, stack);
        });
    // Started inside a transaction of this store that is no longer running
    // its work: the SDK would still count it as nested, during the commit,
    // and let it through without the lock.
    return ours ? Zone.root.run(run) : run();
  }

  /// Waits for the work that joined [running], also work that joins while
  /// this waits. Its errors belong to whoever started it, who gets them from
  /// the future [transaction] returned.
  Future<void> _awaitJoined(_Running running) async {
    final deadline = DateTime.now().add(_joinedWorkLimit);
    while (running.joined.isNotEmpty) {
      final pending = List.of(running.joined);
      running.joined.clear();
      final left = deadline.difference(DateTime.now());
      try {
        await Future.wait(
          pending.map((f) => f.then((_) {}, onError: (_) {})),
        ).timeout(left.isNegative ? Duration.zero : left);
      } on TimeoutException {
        Logs().w('Committing without joined store work that is still running');
        return;
      }
    }
  }
}

class _Running {
  final joined = <Future<void>>[];
  bool hadJoined = false;
}
