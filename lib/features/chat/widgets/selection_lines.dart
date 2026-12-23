// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// One line or paragraph of selectable text inside [SelectionLines].
///
/// Text around an inline image or formula is several selectable pieces, which
/// this holds together as one.
class SelectionLine extends StatelessWidget {
  const SelectionLine({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Container(lines: false, child: child);
}

/// Copies what is selected in [child] with the line breaks it is shown with.
///
/// A `SelectionArea` joins the texts in it as they come, which runs the end
/// of one paragraph into the start of the next.
class SelectionLines extends StatelessWidget {
  const SelectionLines({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Container(lines: true, child: child);
}

class _Container extends StatefulWidget {
  const _Container({required this.lines, required this.child});

  final bool lines;
  final Widget child;

  @override
  State<_Container> createState() => _ContainerState();
}

class _ContainerState extends State<_Container> {
  late final _delegate = widget.lines
      ? _LinesDelegate()
      : StaticSelectionContainerDelegate();

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Outside a `SelectionArea`, as on a phone, there is nothing to select.
    if (SelectionContainer.maybeOf(context) == null) return widget.child;
    return SelectionContainer(delegate: _delegate, child: widget.child);
  }
}

class _LinesDelegate extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final text = StringBuffer();
    Rect? last;
    for (final selectable in selectables) {
      final content = selectable.getSelectedContent();
      if (content == null || content.plainText.isEmpty) continue;
      final place = MatrixUtils.transformRect(
        selectable.getTransformTo(null),
        Offset.zero & selectable.size,
      );
      if (last != null) {
        // Beside each other are a list's marker and its text, or the cells of
        // a table row.
        text.write(place.top >= last.bottom - 1 ? '\n' : ' ');
      }
      text.write(content.plainText);
      last = place;
    }
    return last == null ? null : SelectedContent(plainText: text.toString());
  }
}
