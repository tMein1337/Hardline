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
/// at once and its writes go into the outer transaction's slot, after the
/// writes made before it, so they are committed with it, in order. It is
/// not atomic on its own: if it throws halfway, what it wrote before is
/// committed with the outer one, and if the outer one fails, its writes are
/// lost with it. For the sync, which is where joining happens, that is what
/// the SDK does with the sync's own writes too: a failed sync is not
/// acknowledged and comes again from the same point, to-device messages
/// such as room keys included, and the work is done again. Until the
/// commit, reads that go past the stores' caches (`getAllValues` in sqlite,
/// a raw query) do not see its writes, as with the outer transaction's own.
///
/// Every other transaction waits for this store's previous one to finish,
/// commit included. The SDK's own lock is released only after the commit
/// too, but it lets through, as nested, any call from the zone of the
/// transaction it is committing; work that started inside a transaction
/// and outlives it (the fetch above usually does) would land there.
///
/// Joined work that is still writing when the outer work ends is waited for
/// before the commit, for at most [_joinedWorkLimit], so that joined work
/// that waits for something only the end of the outer transaction would
/// bring cannot hold the store for good. Past that a warning is logged, the
/// outer transaction commits without it, and its later writes go straight
/// to the store or into whichever transaction is collecting by then, as
/// without this mixin. What joins in practice (the member fetch, storing
/// decrypted events) only stores what it already has, which takes
/// milliseconds; the limit is for the rare work that does wait, and keeps
/// the stall it causes short.
mixin JoinsNestedTransactions on MatrixSdkDatabase {
  /// Per store: with one key for all, a transaction of another store in
  /// between would hide this store's from [Zone.current].
  final _zoneKey = Object();

  static const _joinedWorkLimit = Duration(seconds: 2);

  /// The transaction of this store that is running its work, or null.
  _Running? _running;

  /// Completes when the last transaction queued on this store has finished.
  Future<void> _last = Future.value();

  /// Whether this runs inside the work of this store's running transaction.
  bool get isInTransaction {
    final outer = Zone.current[_zoneKey];
    return outer != null && identical(outer, _running);
  }

  @override
  Future<void> transaction(Future<void> Function() action) {
    if (isInTransaction) {
      final joined = action();
      _running!.joined.add(joined);
      return joined;
    }

    return _queued(
      () => super.transaction(() async {
        final running = _running = _Running();
        try {
          await runZoned(action, zoneValues: {_zoneKey: running});
        } finally {
          await _awaitJoined(running);
          _running = null;
        }
      }),
    );
  }

  // These take the SDK's lock directly. In the queue too, or they could get
  // the lock ahead of a transaction that was queued before them; but not
  // from inside the running transaction, which would then wait for itself.
  // The SDK lets them through there as nested, and so does this.

  @override
  Future<void> close() =>
      isInTransaction ? super.close() : _queued(super.close);

  @override
  Future<void> clear() =>
      isInTransaction ? super.clear() : _queued(super.clear);

  @override
  Future<void> delete() =>
      isInTransaction ? super.delete() : _queued(super.delete);

  /// Runs [step] once everything queued on this store before it is done.
  Future<void> _queued(Future<void> Function() step) {
    final previous = _last;
    final done = Completer<void>();
    _last = done.future;
    return previous.then((_) => step()).whenComplete(done.complete);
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
}
