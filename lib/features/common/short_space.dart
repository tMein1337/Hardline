// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A list ([messages]) with a [composer] or a question below, which gets most
/// of a short card.
class MessagesAndComposer extends StatelessWidget {
  const MessagesAndComposer({
    super.key,
    required this.messages,
    required this.composer,
    this.shrink = false,
  });

  final Widget messages;

  /// Scrolls by itself where it is taller than the space, as with a
  /// [ShortSpaceScroll].
  final Widget composer;

  /// Only as tall as [messages] needs, instead of filling the space.
  final bool shrink;

  /// Always left for [messages]. A list with no height at all would count its
  /// newest message as read without showing it.
  static const _forMessages = 40.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final room = math.max(0.0, constraints.maxHeight - _forMessages);
      return Column(
        mainAxisSize: shrink ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            fit: shrink ? FlexFit.loose : FlexFit.tight,
            child: messages,
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: room),
            child: _ComposerRoom(height: room, child: composer),
          ),
        ],
      );
    },
  );
}

/// How much height the composer's [MessagesAndComposer] has.
class _ComposerRoom extends InheritedWidget {
  const _ComposerRoom({required this.height, required super.child});

  final double height;

  static double? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ComposerRoom>()?.height;

  @override
  bool updateShouldNotify(_ComposerRoom old) => old.height != height;
}

/// The part of a [MessagesAndComposer]'s composer that scrolls where it does
/// not fit, from its bottom up: the field and its buttons, or a question.
/// Anywhere else it is just the [child].
class ShortSpaceScroll extends StatelessWidget {
  const ShortSpaceScroll({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _ComposerRoom.of(context) == null
      ? child
      : SingleChildScrollView(primary: false, reverse: true, child: child);
}
