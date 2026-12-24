// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

import '../util/display_name.dart';

/// The state event that makes a room a group chat, set when it is created.
///
/// In the room rather than in `m.direct`: everybody in the group sees it, and
/// `m.direct` belongs to one person each. A group listed there would be
/// opened by "Send message" to one of its members.
const kGroupChatType = 'io.hardline.group';

/// Its content. Not empty, which is how a state event reads once redacted.
const kGroupChatContent = <String, Object?>{'version': 1};

/// Whether [room] is a chat between several people, made as one.
bool isGroupChat(Room room) =>
    !room.isSpace &&
    !room.isDirectChat &&
    (room.getState(kGroupChatType)?.content.isNotEmpty ?? false);

/// Whether [room] is listed with the people under Home: a direct chat or a
/// group chat.
bool isPeopleChat(Room room) => room.isDirectChat || isGroupChat(room);

/// Somebody in a group chat, as its picture shows them.
typedef GroupFace = ({String userId, String name, String? avatarMxc});

/// The people two of whom stand in for a group chat's missing picture, and
/// who name it while it has no name. Not this account.
List<GroupFace> groupFaces(Room room) => [
  for (final id in _others(room))
    if (room.unsafeGetUserFromMemoryOrFallback(id) case final user)
      (
        userId: id,
        name: displaySafeName(user.calcDisplayname()),
        avatarMxc: user.avatarUrl?.toString(),
      ),
];

List<String> _others(Room room) {
  final me = room.client.userID;
  final others = {
    for (final user in room.getParticipants(const [
      Membership.join,
      Membership.invite,
    ]))
      if (user.id != me) user.id,
  };
  // Until all members are loaded: with one of them alone, the group would read
  // as the direct chat with that person. Not after, because the server names
  // no heroes while the room has a name, and those from earlier go out of date.
  if (!room.participantListComplete) {
    others.addAll([
      for (final id in room.summary.mHeroes ?? const <String>[])
        if (id.isNotEmpty &&
            id != me &&
            room.getState(EventTypes.RoomMember, id) == null)
          id,
    ]);
  }
  return (others.toList()..sort()).take(5).toList();
}

/// Everybody in the group and everybody invited to it.
int groupMemberCount(Room room) {
  final summary = room.summary;
  final joined = summary.mJoinedMemberCount;
  if (joined == null) {
    return room.getParticipants(const [
      Membership.join,
      Membership.invite,
    ]).length;
  }
  return joined + (summary.mInvitedMemberCount ?? 0);
}

extension RoomShownName on Room {
  /// What the app calls this room.
  ///
  /// The SDK's name, but a group chat without a name of its own is called by
  /// its members alone, not "Group with …".
  String shownName([
    MatrixLocalizations i18n = const MatrixDefaultLocalizations(),
  ]) {
    if (name.isEmpty && canonicalAlias.isEmpty && isGroupChat(this)) {
      final names = [for (final face in groupFaces(this)) face.name];
      final more = groupMemberCount(this) - 1 - names.length;
      if (names.isNotEmpty) {
        return [...names, if (more > 0) '+$more'].join(', ');
      }
    }
    return getLocalizedDisplayname(i18n);
  }
}
