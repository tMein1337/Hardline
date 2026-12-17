// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How many rooms [RecentRooms] remembers.
const kRecentRoomsMax = 20;

/// The rooms opened in this session, most recent first.
///
/// Only in memory: which rooms somebody looks at, and when, is nothing to
/// leave on the disk. A restart starts the list afresh.
class RecentRooms extends Notifier<List<String>> {
  @override
  List<String> build() => const [];

  void visit(String roomId) {
    if (state.firstOrNull == roomId) return;
    state = [
      roomId,
      for (final id in state)
        if (id != roomId) id,
    ].take(kRecentRoomsMax).toList();
  }
}

final recentRoomsProvider = NotifierProvider<RecentRooms, List<String>>(
  RecentRooms.new,
);
