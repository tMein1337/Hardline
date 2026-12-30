// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../core/matrix/group_chats.dart';
import '../../common/mx_avatar.dart';
import '../../rooms/widgets/room_avatar.dart';

/// The picture of a chat in the dock: a room has the shape of a space there,
/// a direct or group chat that of a person.
class DockChatPicture extends StatelessWidget {
  const DockChatPicture({
    super.key,
    required this.id,
    required this.name,
    required this.avatarMxc,
    required this.isPeople,
    required this.faces,
    required this.size,
    required this.radius,
  });

  final String id;
  final String name;
  final String? avatarMxc;

  /// Whether it is a direct or group chat rather than a room.
  final bool isPeople;

  /// See [RoomAvatar.faces].
  final List<GroupFace> faces;

  final double size;

  /// The corners of a room.
  final double radius;

  @override
  Widget build(BuildContext context) => isPeople
      ? RoomAvatar(
          name: name,
          seed: id,
          mxcUri: avatarMxc,
          faces: faces,
          size: size,
        )
      : MxAvatar(
          name: name,
          seed: id,
          mxcUri: avatarMxc,
          size: size,
          borderRadius: BorderRadius.circular(radius),
        );
}
