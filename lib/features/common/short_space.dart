// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Lays [child] out at least [height] tall, and scrolls it where there is
/// less room than that. For a card that can be dragged very short.
class AtLeastHeight extends StatelessWidget {
  const AtLeastHeight({super.key, required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      primary: false,
      child: SizedBox(
        height: math.max(height, constraints.maxHeight),
        child: child,
      ),
    ),
  );
}

/// A chat's [messages] with its [composer] below. A composer taller than the
/// space (a long draft, the people to mention) scrolls, with the field and its
/// buttons in view, instead of being cut off.
class MessagesAndComposer extends StatelessWidget {
  const MessagesAndComposer({
    super.key,
    required this.messages,
    required this.composer,
  });

  final Widget messages;
  final Widget composer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: messages),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: SingleChildScrollView(
            primary: false,
            reverse: true,
            child: _ComposerRoom(
              height: constraints.maxHeight,
              child: composer,
            ),
          ),
        ),
      ],
    ),
  );
}

/// How much height the composer's [MessagesAndComposer] has.
class _ComposerRoom extends InheritedWidget {
  const _ComposerRoom({required this.height, required super.child});

  final double height;

  @override
  bool updateShouldNotify(_ComposerRoom old) => old.height != height;
}

/// The rows a composer offers above its field. In a [MessagesAndComposer] too
/// short for all of them they scroll by themselves, along with the selected
/// one, and leave the field in view.
class ComposerSuggestions extends StatefulWidget {
  const ComposerSuggestions({
    super.key,
    required this.count,
    required this.selected,
    required this.child,
  });

  final int count;
  final int selected;

  /// The rows, all of the same height.
  final Widget child;

  /// The field below with one line in it, and the least left for the rows.
  static const _field = 64.0;
  static const _least = 44.0;

  @override
  State<ComposerSuggestions> createState() => _ComposerSuggestionsState();
}

class _ComposerSuggestionsState extends State<ComposerSuggestions> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(ComposerSuggestions old) {
    super.didUpdateWidget(old);
    if (old.selected == widget.selected && old.count == widget.count) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // As far down the scrolling as the row is down the list, which keeps
      // every row in view when it is the selected one.
      final last = math.max(1, widget.count - 1);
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
    final room = context
        .dependOnInheritedWidgetOfExactType<_ComposerRoom>()
        ?.height;
    if (room == null) return widget.child;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(
          ComposerSuggestions._least,
          room - ComposerSuggestions._field,
        ),
      ),
      child: SingleChildScrollView(
        controller: _scroll,
        primary: false,
        child: widget.child,
      ),
    );
  }
}
