// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import '../../people/person_cards.dart';

/// Right-click on somebody, from anywhere their name or face is drawn: the
/// person card at the mouse.
///
/// A static `show`, so the callers (`MessageTile`, which is a plain
/// `StatelessWidget`) need no `WidgetRef` of their own.
abstract final class UserContextMenu {
  /// [roomId] is the direct chat the row stands for, if any. A chat row is a
  /// person *and* a room, and right-click can only mean one of them. It means
  /// the person, so the room's settings are offered in the card too.
  ///
  /// [seenIn] is the room they were met in, where they can be moderated.
  static Future<void> show(
    BuildContext context, {
    required String userId,
    required String displayName,
    String? avatarMxc,
    String? roomId,
    String? seenIn,
  }) => showPersonMenu(
    context,
    PersonRef(
      userId: userId,
      displayName: displayName,
      avatarMxc: avatarMxc,
      directRoomId: roomId,
      roomId: seenIn,
    ),
  );
}
