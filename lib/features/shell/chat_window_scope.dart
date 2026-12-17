// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

/// Tells what is below it that it is drawn in a chat window, where what is
/// about the main window (the side card) has no place.
class ChatWindowScope extends InheritedWidget {
  const ChatWindowScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChatWindowScope>() != null;

  @override
  bool updateShouldNotify(ChatWindowScope oldWidget) => false;
}
