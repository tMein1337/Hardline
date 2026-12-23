// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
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

/// A list ([messages]) with a [composer] or a question below. One taller than
/// the space (a long draft, the people to mention) scrolls, with the field and
/// its buttons in view, instead of being cut off.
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
/// one, and leave the rest of the composer in view where it fits.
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

  /// The least height left for the rows: one of them.
  static const _least = 44.0;

  @override
  State<ComposerSuggestions> createState() => _ComposerSuggestionsState();
}

class _ComposerSuggestionsState extends State<ComposerSuggestions> {
  final _scroll = ScrollController();

  /// How tall the rest of the composer is.
  double _below = 0;

  @override
  void initState() {
    super.initState();
    _fit(show: true);
  }

  @override
  void didUpdateWidget(ComposerSuggestions old) {
    super.didUpdateWidget(old);
    _fit(
      show: old.selected != widget.selected || !listEquals(old.ids, widget.ids),
    );
  }

  /// Measures the rest of the composer, and with [show] brings the selected
  /// row into view.
  void _fit({required bool show}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final outer = mounted ? _outer : null;
      if (outer == null || !_scroll.hasClients) return;
      final whole = outer.viewportDimension + outer.maxScrollExtent;
      final below = whole - context.size!.height;
      if ((below - _below).abs() > 0.5) {
        setState(() => _below = below);
        // Laid out anew first.
        _fit(show: show);
        return;
      }
      if (!show) return;
      // As far down the scrolling as the row is down the list, which keeps
      // every row in view when it is the selected one.
      final last = math.max(1, widget.ids.length - 1);
      _scroll.jumpTo(_scroll.position.maxScrollExtent * widget.selected / last);
      // Not even one row fits above the rest: the rows go first.
      outer.jumpTo(outer.maxScrollExtent);
    });
  }

  /// The scroll position of the whole composer.
  ScrollPosition? get _outer =>
      context.getInheritedWidgetOfExactType<_ComposerRoom>() == null
      ? null
      : Scrollable.maybeOf(context)?.position;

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
        maxHeight: math.max(ComposerSuggestions._least, room - _below),
      ),
      child: SingleChildScrollView(
        controller: _scroll,
        primary: false,
        child: widget.child,
      ),
    );
  }
}
