// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/room_capabilities.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';

/// The messages pinned in a room, and whether this account may change them.
///
/// A room's pins are one state event, `m.room.pinned_events`, holding a list of
/// event ids. Every member sees the same list; pinning is changing that event.
@immutable
class PinnedMessages {
  const PinnedMessages({required this.ids, required this.canEdit});

  static const none = PinnedMessages(ids: [], canEdit: false);

  /// As the event lists them. Clients append new pins, so the last is the
  /// newest.
  final List<String> ids;

  /// Whether this account may pin and unpin.
  final bool canEdit;

  bool get isEmpty => ids.isEmpty;

  bool contains(String eventId) => ids.contains(eventId);

  /// Newest pin first: the order the banner and the list show them in, since
  /// what was pinned last is most likely what people are meant to see now.
  List<String> get newestFirst => ids.reversed.toList(growable: false);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PinnedMessages &&
          canEdit == other.canEdit &&
          listEquals(ids, other.ids);

  @override
  int get hashCode => Object.hash(canEdit, Object.hashAll(ids));
}

/// The pins of the room with this id.
///
/// Compared by value, so a sync that leaves the pins alone rebuilds nothing.
final pinnedMessagesProvider = Provider.family<PinnedMessages, String>((
  ref,
  roomId,
) {
  ref.watch(matrixTickProvider);
  final room = ref.watch(clientProvider).getRoomById(roomId);
  if (room == null) return PinnedMessages.none;
  return PinnedMessages(
    ids: List.unmodifiable(room.pinnedEventIds),
    canEdit: canPinMessages(room),
  );
});

/// [ids] with [eventId] pinned: added at the end, the newest place.
List<String> withPin(List<String> ids, String eventId) =>
    ids.contains(eventId) ? ids : [...ids, eventId];

/// [ids] without [eventId].
List<String> withoutPin(List<String> ids, String eventId) => [
  for (final id in ids)
    if (id != eventId) id,
];

/// Pins [eventId] in [room], or unpins it.
///
/// Reads the list afresh rather than taking one from a widget: a pin somebody
/// else made since the screen last rebuilt would otherwise be overwritten.
/// Sends nothing when the message is already the way it is asked to be.
Future<void> setPinned(
  Room room,
  String eventId, {
  required bool pinned,
}) async {
  final current = room.pinnedEventIds;
  final next = pinned
      ? withPin(current, eventId)
      : withoutPin(current, eventId);
  if (listEquals(next, current)) return;
  await room.setPinnedEvents(next);
}
