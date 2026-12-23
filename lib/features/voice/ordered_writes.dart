// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';

/// Keeps writes to one state key per room in the order they were asked for.
///
/// The server keeps whatever arrives last. Sent side by side, a slow publish
/// could list us again after the withdrawal, and a slow withdrawal remove us
/// after a rejoin.
class OrderedWrites {
  OrderedWrites({this.patience = const Duration(seconds: 1)});

  /// How long a write waits for the one before it.
  ///
  /// Short, because closing the app gives a hang-up only a few seconds. One
  /// that runs out of it goes ahead, and is sent once more when the one it
  /// overtook has ended: that one may have arrived last.
  final Duration patience;

  final _last = <String, Future<bool>>{};

  /// Completes once nothing asked for so far can still arrive in the room, with
  /// whether the last write is known to stand.
  Future<bool> settled(String roomId) =>
      _last[roomId] ?? Future<bool>.value(true);

  Future<T> run<T>(String roomId, Future<T> Function() write) async {
    final previous = _last[roomId];
    final settled = Completer<bool>();
    _last[roomId] = settled.future;
    var overtook = false;
    try {
      await previous?.timeout(patience, onTimeout: () => overtook = true);
      return await write();
    } finally {
      unawaited(_settle(roomId, settled, overtook ? previous : null, write));
    }
  }

  Future<void> _settle(
    String roomId,
    Completer<bool> settled,
    Future<void>? overtaken,
    Future<void> Function() write,
  ) async {
    bool isLast() => identical(_last[roomId], settled.future);
    var stands = true;
    if (overtaken != null) {
      await overtaken;
      try {
        if (isLast()) await write();
      } catch (error) {
        stands = false;
        debugPrint('[voice] repeating a membership write failed: $error');
      }
    }
    if (isLast()) unawaited(_last.remove(roomId));
    settled.complete(stands);
  }
}
