// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How many cards that belong to a room or space in the lists are open: its
/// right-click menu and what that leads to.
///
/// Meanwhile the pointer is on the card, not on the list it came from, and
/// the lists that hide without the pointer stay out for it.
class RoomCardsOpen extends Notifier<int> {
  @override
  int build() => 0;

  void _change(int by) {
    if (ref.mounted) state += by;
  }
}

final roomCardsOpenProvider = NotifierProvider<RoomCardsOpen, int>(
  RoomCardsOpen.new,
);

/// Shows a card of a room's with [show] and counts it while it is open.
Future<void> whileRoomCardOpen(
  BuildContext context,
  Future<void> Function() show,
) async {
  final open = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(roomCardsOpenProvider.notifier);
  open._change(1);
  try {
    await show();
  } finally {
    open._change(-1);
  }
}
