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
/// Here a nested transaction simply runs its work: the writes go into the
/// outer transaction's slot and are committed with it, in order.
mixin JoinsNestedTransactions on MatrixSdkDatabase {
  static final _active = Object();

  @override
  Future<void> transaction(Future<void> Function() action) {
    if (identical(Zone.current[_active], this)) return action();
    return super.transaction(
      () => runZoned(action, zoneValues: {_active: this}),
    );
  }
}
