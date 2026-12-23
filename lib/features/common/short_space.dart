// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// A list ([messages]) with a [composer] or a question below. One taller than
/// the space (a long draft, the people to mention) scrolls, with the field and
/// its buttons in view, instead of being cut off.
class MessagesAndComposer extends StatefulWidget {
  const MessagesAndComposer({
    super.key,
    required this.messages,
    required this.composer,
    this.shrink = false,
  });

  final Widget messages;
  final Widget composer;

  /// Only as tall as [messages] needs, instead of filling the space.
  final bool shrink;

  @override
  State<MessagesAndComposer> createState() => _MessagesAndComposerState();
}

class _MessagesAndComposerState extends State<MessagesAndComposer> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      mainAxisSize: widget.shrink ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          fit: widget.shrink ? FlexFit.loose : FlexFit.tight,
          child: widget.messages,
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: SingleChildScrollView(
            controller: _scroll,
            primary: false,
            reverse: true,
            child: _ComposerRoom(
              height: constraints.maxHeight,
              scroll: _scroll,
              child: widget.composer,
            ),
          ),
        ),
      ],
    ),
  );
}

/// How much height the composer's [MessagesAndComposer] has, and how it
/// scrolls.
class _ComposerRoom extends InheritedWidget {
  const _ComposerRoom({
    required this.height,
    required this.scroll,
    required super.child,
  });

  final double height;
  final ScrollController scroll;

  @override
  bool updateShouldNotify(_ComposerRoom old) =>
      old.height != height || old.scroll != scroll;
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

  /// The scrolling of the whole composer, in a [MessagesAndComposer].
  ScrollController? _composer;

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
      final composer = _composer;
      if (!mounted || composer == null) return;
      if (!composer.hasClients || !_scroll.hasClients) return;
      final outer = composer.position;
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

  /// Once the rows are gone, the field is what counts again: its bottom, or
  /// where in it someone is typing.
  @override
  void deactivate() {
    final composer = _composer;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted || composer == null || !composer.hasClients) return;
      composer.jumpTo(0);
      final field = FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>();
      final room = field?.context
          .getInheritedWidgetOfExactType<_ComposerRoom>();
      if (field == null || room?.scroll != composer) return;
      final caret = field.textEditingValue.selection;
      if (caret.isValid) field.bringIntoView(caret.extent);
    });
    super.deactivate();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = context.dependOnInheritedWidgetOfExactType<_ComposerRoom>();
    _composer = room?.scroll;
    if (room == null) return widget.child;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(ComposerSuggestions._least, room.height - _below),
      ),
      child: SingleChildScrollView(
        controller: _scroll,
        primary: false,
        child: widget.child,
      ),
    );
  }
}
