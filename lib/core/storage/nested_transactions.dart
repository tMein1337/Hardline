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
/// outer one.
///
/// Only a transaction that is still running can be joined. Work that was
/// started inside one and outlives it (the fetch above usually does) carries
/// the zone along; when it opens a transaction later, it waits for the lock
/// and gets a commit of its own like any other.
mixin JoinsNestedTransactions on MatrixSdkDatabase {
  static final _zoneKey = Object();

  /// The transaction that holds the store's lock and has not finished its
  /// work yet, or null.
  _Running? _running;

  @override
  Future<void> transaction(Future<void> Function() action) {
    final outer = Zone.current[_zoneKey];
    if (outer is _Running && identical(outer, _running)) {
      final joined = action();
      outer.joined.add(joined);
      return joined;
    }
    final running = _Running();
    return super.transaction(() async {
      _running = running;
      try {
        await runZoned(action, zoneValues: {_zoneKey: running});
        // Joined work can still be writing after the outer action returned.
        // Its errors belong to whoever started it, who gets them from the
        // future returned above.
        while (running.joined.isNotEmpty) {
          final pending = List.of(running.joined);
          running.joined.clear();
          await Future.wait(
            pending.map((f) => f.then((_) {}, onError: (_) {})),
          );
        }
      } finally {
        _running = null;
      }
    });
  }
}

class _Running {
  final joined = <Future<void>>[];
}
