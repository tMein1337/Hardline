// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

/// Tells what is below it that it is drawn in a chat window, where what is
/// about the main window (the side card) has no place.
class ChatWindowScope extends InheritedWidget {
  const ChatWindowScope({
    super.key,
    required this.viewId,
    required super.child,
  });

  /// The window's view, as `ChatWindowEntry.viewId` has it.
  final int viewId;

  static bool of(BuildContext context) => viewIdOf(context) != null;

  /// The view id of the chat window [context] is in, or null in the main
  /// window.
  static int? viewIdOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChatWindowScope>()?.viewId;

  @override
  bool updateShouldNotify(ChatWindowScope oldWidget) =>
      oldWidget.viewId != viewId;
}
