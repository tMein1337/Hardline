// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../space_summary.dart';

/// The picture of a space. "Other rooms" has none of its own and looks like
/// any space without one, with its sign in the place of initials.
///
/// Not for Home, which is drawn as an icon.
class SpacePicture extends StatelessWidget {
  const SpacePicture({
    super.key,
    required this.space,
    required this.size,
    this.radius,
  });

  final SpaceSummary space;
  final double size;

  /// The theme's avatar shape without one.
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final corners = switch (radius) {
      final radius? => BorderRadius.circular(radius),
      null => null,
    };
    if (!space.isOther) {
      return MxAvatar(
        name: space.name,
        seed: space.id,
        mxcUri: space.avatarMxc,
        size: size,
        borderRadius: corners,
      );
    }
    final colors = context.colors;
    return Container(
      width: size,
      height: size,
      decoration: ShapeDecoration(
        color: colors.avatarColorAwayFromAccent(space.id),
        shape: corners == null
            ? context.shapes.avatar(size)
            : RoundedRectangleBorder(borderRadius: corners),
      ),
      child: Icon(Icons.tag, size: size * 0.5, color: colors.textOnAccent),
    );
  }
}
