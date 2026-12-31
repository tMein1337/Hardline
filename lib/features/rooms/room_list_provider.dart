// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../../core/matrix/hardline_client.dart';
import '../../core/matrix/hero_loader.dart';
import '../../core/matrix/room_buckets.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../core/util/snapshot_list.dart';
import '../spaces/space_summary.dart';
import 'room_list_item.dart';
import '../voice/voice_joinability.dart';
import '../../core/util/display_name.dart';

/// The rooms shown in the channel column for a given space.
///
/// Keyed by space id, so switching spaces creates a separate family instance
/// and leaves the rail's own subscription untouched.
///
/// Recomputes on every tick, but the resulting [ListSnapshot] has value
/// equality — a sync that changed nothing visible produces an equal snapshot
/// and notifies nobody.
final roomListProvider = Provider.family<ListSnapshot<RoomListItem>, String>((
  ref,
  spaceId,
) {
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);

  final rooms = switch (spaceId) {
    kHomeSpaceId => homeRooms(client),
    kOtherRoomsId => otherRooms(client),
    kDirectRoomsId => directRooms(client),
    _ => roomsOfSpace(client, spaceId),
  };

  // Direct chats have no name until their members are loaded. This is
  // fire-once-per-room; see HeroLoader for why that matters.
  ref.read(heroLoaderProvider).ensureLoaded(rooms);

  return ListSnapshot([for (final room in rooms) RoomListItem.from(room)]);
});

/// Key for [roomListProvider] that lists every direct and group chat: Home's list in
/// the floating layouts. Not a selectable space.
const kDirectRoomsId = '@direct';

/// Header details for the open room.
///
/// Separate from the list so renaming a room does not rebuild every tile, and
/// so the chat header does not rebuild when some other room's unread changes.
final roomHeaderProvider = Provider.family<RoomHeader?, String>((ref, roomId) {
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  final room = client is HardlineClient
      ? client.roomToShow(roomId)
      : client.getRoomById(roomId);
  return room == null ? null : RoomHeader.from(room);
});

@immutable
class RoomHeader {
  const RoomHeader({
    required this.id,
    required this.name,
    required this.topic,
    required this.isEncrypted,
    required this.isDirect,
    this.avatarMxc,
    this.faces = const [],
    this.groupMembers,
    this.voiceJoinability = VoiceJoinability.notJoined,
  });

  final String id;
  final String name;
  final String topic;
  final bool isEncrypted;

  /// Whether it is a chat with people: a direct chat, or a group chat.
  final bool isDirect;

  /// A group chat's own picture; null for every other room.
  final String? avatarMxc;

  /// Two of a group chat's members, for its picture while it has none.
  final List<GroupFace> faces;

  /// How many are in a group chat; null for every other room.
  final int? groupMembers;

  bool get isGroup => groupMembers != null;

  /// Whether a call can be started here, for a chat window's call button.
  final VoiceJoinability voiceJoinability;

  factory RoomHeader.from(Room room) => RoomHeader(
    id: room.id,
    name: displaySafeName(room.shownName()),
    topic: room.topic,
    isEncrypted: room.encrypted,
    isDirect: isPeopleChat(room),
    avatarMxc: isGroupChat(room) ? room.avatar?.toString() : null,
    faces: isGroupChat(room) ? groupFaces(room).take(2).toList() : const [],
    groupMembers: isGroupChat(room) ? groupMemberCount(room) : null,
    voiceJoinability: joinabilityOf(room),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RoomHeader &&
          id == other.id &&
          name == other.name &&
          topic == other.topic &&
          isEncrypted == other.isEncrypted &&
          isDirect == other.isDirect &&
          avatarMxc == other.avatarMxc &&
          listEquals(faces, other.faces) &&
          groupMembers == other.groupMembers &&
          voiceJoinability == other.voiceJoinability;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    topic,
    isEncrypted,
    isDirect,
    avatarMxc,
    Object.hashAll(faces),
    groupMembers,
    voiceJoinability,
  );
}
