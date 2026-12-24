// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../core/matrix/group_chats.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';

/// A chat's picture: its own, or two of a group chat's [faces] overlapping
/// while it has none.
class RoomAvatar extends StatelessWidget {
  const RoomAvatar({
    super.key,
    required this.name,
    required this.seed,
    required this.size,
    this.mxcUri,
    this.faces = const [],
  });

  final String name;
  final String seed;
  final String? mxcUri;
  final double size;

  /// Empty for anything but a group chat.
  final List<GroupFace> faces;

  /// How much of the picture each face takes, and the gap between the two.
  static const _share = 0.7;
  static const _gap = 2.0;

  @override
  Widget build(BuildContext context) {
    if ((mxcUri?.isNotEmpty ?? false) || faces.length < 2) {
      return MxAvatar(name: name, seed: seed, mxcUri: mxcUri, size: size);
    }
    final face = size * _share;
    Widget picture(GroupFace person) => MxAvatar(
      name: person.name,
      seed: person.userId,
      mxcUri: person.avatarMxc,
      size: face,
    );
    return SizedBox.square(
      dimension: size,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            // Cut out around the front face rather than ringed in a colour:
            // the row behind changes colour when hovered or selected.
            child: ClipPath(
              clipper: _CutOut(
                shape: context.shapes.avatar(face + 2 * _gap),
                offset: size - face - _gap,
                extent: face + 2 * _gap,
              ),
              child: picture(faces[0]),
            ),
          ),
          Positioned(right: 0, bottom: 0, child: picture(faces[1])),
        ],
      ),
    );
  }
}

class _CutOut extends CustomClipper<Path> {
  const _CutOut({
    required this.shape,
    required this.offset,
    required this.extent,
  });

  final ShapeBorder shape;
  final double offset;
  final double extent;

  @override
  Path getClip(Size size) => Path.combine(
    PathOperation.difference,
    Path()..addRect(Offset.zero & size),
    shape.getOuterPath(Rect.fromLTWH(offset, offset, extent, extent)),
  );

  @override
  bool shouldReclip(_CutOut old) =>
      old.shape != shape || old.offset != offset || old.extent != extent;
}
