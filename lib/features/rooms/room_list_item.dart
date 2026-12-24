// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../voice/voice_joinability.dart';
import 'room_tags.dart';
import '../../core/util/display_name.dart';

/// Everything the room list renders, and nothing else.
///
/// Named `RoomListItem` rather than `RoomSummary` because the Matrix SDK
/// exports its own `RoomSummary` (the `m.room.summary` wire type) and the two
/// would collide in every file that imports both.
///
/// Critically this holds no `Room` reference. `Room` is mutated in place by the
/// SDK, so keeping one here would make equality meaningless and defeat the
/// snapshot mechanism described in `snapshot_list.dart` — the app would still
/// work, but would repaint every column on every sync. Only add a field here
/// when a widget actually draws it.
@immutable
class RoomListItem {
  const RoomListItem({
    required this.id,
    required this.name,
    required this.avatarMxc,
    required this.isDirect,
    this.faces = const [],
    this.groupMembers,
    required this.directUserId,
    required this.isEncrypted,
    required this.notificationCount,
    required this.highlightCount,
    required this.voiceJoinability,
    this.placement = RoomPlacement.normal,
    this.markedUnread = false,
  });

  final String id;
  final String name;

  /// The raw `mxc://` string; resolving it to an HTTP URL is async and happens
  /// in the avatar widget.
  final String? avatarMxc;

  /// Whether it is listed with the people: a direct chat, or a group chat.
  final bool isDirect;

  /// Two of a group chat's members, for its picture while it has none.
  final List<GroupFace> faces;

  /// How many are in a group chat; null for every other room.
  final int? groupMembers;

  bool get isGroup => groupMembers != null;

  /// The other person, when this row is a direct chat.
  ///
  /// Null for a channel. Carried so the row can offer their profile on
  /// right-click without the tile needing a `Room` — which it deliberately
  /// does not hold, see the note at the top of this file.
  final String? directUserId;
  final bool isEncrypted;
  final int notificationCount;
  final int highlightCount;

  /// Whether a call can be joined here, and at what cost.
  ///
  /// Part of the snapshot rather than something the tile derives itself: it
  /// comes from power levels, so a tile computing it would have to watch
  /// `matrixTickProvider` and every tile would repaint on every sync. Carried
  /// here it is value-compared like everything else, and a sync that changed
  /// no permissions notifies nobody.
  final VoiceJoinability voiceJoinability;

  /// Favourite, ordinary or low priority: which section of the list it is
  /// drawn in.
  final RoomPlacement placement;

  /// Marked unread by hand (`m.marked_unread`), here or in another client.
  final bool markedUnread;

  bool get hasUnread => notificationCount > 0 || markedUnread;
  bool get hasMention => highlightCount > 0;

  /// What the room adds to a total of unread messages. Marked unread by hand
  /// it has nothing to count, but still counts as one.
  int get unreadTotal =>
      notificationCount == 0 && markedUnread ? 1 : notificationCount;

  /// Whether to offer a call button at all.
  bool get canStartVoice =>
      voiceJoinability == VoiceJoinability.joinable ||
      voiceJoinability == VoiceJoinability.needsEnabling;

  factory RoomListItem.from(Room room) => RoomListItem(
    id: room.id,
    name: displaySafeName(room.shownName()),
    avatarMxc: room.avatar?.toString(),
    isDirect: isPeopleChat(room),
    faces: isGroupChat(room) ? groupFaces(room).take(2).toList() : const [],
    groupMembers: isGroupChat(room) ? groupMemberCount(room) : null,
    directUserId: room.directChatMatrixID,
    isEncrypted: room.encrypted,
    notificationCount: room.notificationCount,
    highlightCount: room.highlightCount,
    voiceJoinability: joinabilityOf(room),
    placement: placementOf(room),
    markedUnread: room.markedUnread,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RoomListItem &&
          id == other.id &&
          name == other.name &&
          avatarMxc == other.avatarMxc &&
          isDirect == other.isDirect &&
          listEquals(faces, other.faces) &&
          groupMembers == other.groupMembers &&
          directUserId == other.directUserId &&
          isEncrypted == other.isEncrypted &&
          notificationCount == other.notificationCount &&
          highlightCount == other.highlightCount &&
          voiceJoinability == other.voiceJoinability &&
          placement == other.placement &&
          markedUnread == other.markedUnread;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    avatarMxc,
    isDirect,
    Object.hashAll(faces),
    groupMembers,
    directUserId,
    isEncrypted,
    notificationCount,
    highlightCount,
    voiceJoinability,
    placement,
    markedUnread,
  );
}
