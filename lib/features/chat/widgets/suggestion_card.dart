// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/context_card.dart';
import '../../common/hoverable.dart';
import '../../phone/phone_layout.dart';
import '../../common/emoji_text.dart';

/// One row of a [SuggestionCard].
@immutable
class Suggestion {
  const Suggestion({
    this.key,
    required this.leading,
    required this.title,
    this.detail,
    required this.onPick,
  });

  final Key? key;

  /// The picture in front, in a column [leadingWidth] wide.
  final Widget leading;
  final InlineSpan title;

  /// Muted, at the right edge.
  final String? detail;
  final VoidCallback onPick;

  static const leadingWidth = 24.0;
}

/// [text] with the [length] characters from [start] in bold: what was typed.
/// Nothing is bold when [start] is negative.
TextSpan highlightMatch(String text, {int start = -1, int length = 0}) {
  if (start < 0 || length <= 0) {
    return TextSpan(children: emojiSpans(text));
  }
  return TextSpan(
    children: [
      ...emojiSpans(text.substring(0, start)),
      ...emojiSpans(
        text.substring(start, start + length),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      ...emojiSpans(text.substring(start + length)),
    ],
  );
}

/// What the composer offers while something is being typed: people after `@`,
/// emoji after `:`. Drawn above the composer and as wide as it.
///
/// Keyboard-first: the composer moves [selected] and picks. Clicking works too,
/// for the people who look.
class SuggestionCard extends StatelessWidget {
  const SuggestionCard({
    super.key,
    this.header,
    required this.suggestions,
    required this.selected,
  });

  final String? header;
  final List<Suggestion> suggestions;

  /// The row Enter picks, or null while there is none.
  final int? selected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      // Part of the text field, so that a click here does not take the focus
      // (and on a phone the keyboard) away from it.
      child: TextFieldTapRegion(
        child: ContextCardSurface(
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (header case final header?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                    child: EmojiText(
                      header,
                      style: context.text.timestamp.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                for (final (index, suggestion) in suggestions.indexed)
                  _SuggestionRow(
                    key: suggestion.key,
                    suggestion: suggestion,
                    index: index,
                    selected: index == selected,
                    inView: index == (selected ?? 0),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SuggestionRow extends StatefulWidget {
  const _SuggestionRow({
    super.key,
    required this.suggestion,
    required this.index,
    required this.selected,
    required this.inView,
  });

  final Suggestion suggestion;
  final int index;
  final bool selected;

  /// Whether the list scrolls to this row: the chosen one, or else the first.
  final bool inView;

  @override
  State<_SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends State<_SuggestionRow> {
  @override
  void initState() {
    super.initState();
    // Typing on puts a new row first while the list may still be scrolled.
    if (widget.inView) _scrollIntoView();
  }

  @override
  void didUpdateWidget(_SuggestionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Typing on can move the chosen row, too, and the first may be scrolled away
    // by the time it is chosen.
    if (widget.inView &&
        (!oldWidget.inView ||
            widget.index != oldWidget.index ||
            widget.selected && !oldWidget.selected)) {
      _scrollIntoView();
    }
  }

  void _scrollIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final policy in [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        unawaited(Scrollable.ensureVisible(context, alignmentPolicy: policy));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final radius = (shapes.cardRadius * 0.5).clamp(3.0, 12.0).toDouble();

    return Hoverable(
      onTap: widget.suggestion.onPick,
      builder: (context, hovered) => Container(
        constraints: BoxConstraints(
          minHeight: isPhoneLayout(context) ? kPhoneTouchTarget : 36,
        ),
        decoration: ShapeDecoration(
          color: widget.selected
              ? colors.cardSelected
              : hovered
              ? colors.listItemHover
              : null,
          shape: shapes.rounded(radius),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Semantics(
          selected: widget.selected,
          child: Row(
            spacing: 10,
            children: [
              SizedBox(
                width: Suggestion.leadingWidth,
                child: Center(child: widget.suggestion.leading),
              ),
              Expanded(child: _NameAndDetail(suggestion: widget.suggestion)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The title, and the detail in whatever room it leaves. The detail is cut
/// short before the title is, but never gone: it may be all that tells two
/// people of one name apart.
class _NameAndDetail extends StatelessWidget {
  const _NameAndDetail({required this.suggestion});

  final Suggestion suggestion;

  @override
  Widget build(BuildContext context) {
    final title = Text.rich(
      suggestion.title,
      style: context.text.messageBody.copyWith(
        color: context.colors.textPrimary,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final detail = suggestion.detail;
    if (detail == null) return title;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.7),
            child: title,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: EmojiText(
                detail,
                style: context.text.timestamp,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
