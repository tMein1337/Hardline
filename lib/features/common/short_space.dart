// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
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

/// The rows a composer offers above its field. In a [MessagesAndComposer] too
/// short for all of them they scroll by themselves, along with the selected
/// one, and leave room for the field.
class ComposerSuggestions extends StatefulWidget {
  const ComposerSuggestions({
    super.key,
    required this.ids,
    required this.selected,
    required this.child,
  });

  /// What the rows stand for: new ones start at the selected row again.
  final List<String> ids;
  final int selected;

  /// The rows, all of the same height.
  final Widget child;

  @override
  State<ComposerSuggestions> createState() => _ComposerSuggestionsState();
}

class _ComposerSuggestionsState extends State<ComposerSuggestions> {
  /// The least height left for the rows: one of them.
  static const _least = 44.0;

  /// What the field is left with, or half the space where that is less.
  static const _forField = 160.0;

  final _scroll = ScrollController();
  double? _room;

  /// Also the first time, and whenever the space changes.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _room = _ComposerRoom.of(context);
    _showSelected();
  }

  @override
  void didUpdateWidget(ComposerSuggestions old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected || !listEquals(old.ids, widget.ids)) {
      _showSelected();
    }
  }

  void _showSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // As far down the scrolling as the row is down the list, which keeps
      // every row in view when it is the selected one.
      final last = math.max(1, widget.ids.length - 1);
      _scroll.jumpTo(_scroll.position.maxScrollExtent * widget.selected / last);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = _room;
    if (room == null) return widget.child;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(_least, room - math.min(room / 2, _forField)),
      ),
      child: SingleChildScrollView(
        controller: _scroll,
        primary: false,
        child: widget.child,
      ),
    );
  }
}
