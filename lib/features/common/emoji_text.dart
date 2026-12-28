// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// The colour emoji font of each platform. A name the system does not know is
/// skipped.
const _emojiFont = TextStyle(
  fontFamily: 'Noto Color Emoji',
  fontFamilyFallback: ['Apple Color Emoji', 'Segoe UI Emoji'],
);

/// One emoji, with everything that belongs to it: the variation selector, a
/// skin tone, the rest of a joined sequence, the key around a digit.
final _emoji = RegExp(
  r'[#*0-9]\u{FE0F}?\u{20E3}'
  r'|[\u{1F1E6}-\u{1F1FF}]{2}'
  '|$_one(?:\\u{200D}$_one)*',
  unicode: true,
);
const _one =
    r'\p{Extended_Pictographic}'
    '(?:\\u{FE0F}|$_skinTone)?'
    r'[\u{E0020}-\u{E007F}]*';
const _skinTone = r'[\u{1F3FB}-\u{1F3FF}]';

/// What makes a match of [_emoji] a picture rather than a plain symbol: a lone
/// ❤ or ▶ is text until U+FE0F or a skin tone follows.
final _picture = RegExp(
  r'[\u{FE0F}\u{200D}\u{20E3}]|\p{Emoji_Presentation}'
  '|$_skinTone',
  unicode: true,
);

/// [text] as spans, with its emoji set in the colour emoji font.
///
/// Flutter asks the text font first and the emoji font only for what is
/// missing there. Many text fonts (Inter, Arial, DejaVu Sans) have their own
/// black-and-white ❤, ☺ or ⚠, and would win even where U+FE0F asks for the
/// picture.
///
/// [symbolsToo] also draws a symbol without U+FE0F as a picture, for places
/// that hold nothing but emoji.
List<InlineSpan> emojiSpans(
  String text, {
  TextStyle? style,
  GestureRecognizer? recognizer,
  MouseCursor? mouseCursor,
  bool symbolsToo = false,
}) {
  TextSpan span(String part, TextStyle? style) => TextSpan(
    text: part,
    style: style,
    recognizer: recognizer,
    mouseCursor: mouseCursor,
  );

  final spans = <InlineSpan>[];
  var done = 0;
  for (final match in _emoji.allMatches(text)) {
    final emoji = match[0]!;
    if (!symbolsToo && !_picture.hasMatch(emoji)) continue;
    if (match.start > done) {
      spans.add(span(text.substring(done, match.start), style));
    }
    spans.add(span(emoji, style?.merge(_emojiFont) ?? _emojiFont));
    done = match.end;
  }
  if (done < text.length || spans.isEmpty) {
    spans.add(span(text.substring(done), style));
  }
  return spans;
}

/// A [Text] for what people write or name, with its emoji in colour. See
/// [emojiSpans].
class EmojiText extends StatelessWidget {
  const EmojiText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.textScaler,
    this.symbolsToo = false,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextScaler? textScaler;
  final bool symbolsToo;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(children: emojiSpans(text, symbolsToo: symbolsToo)),
    style: style,
    textAlign: textAlign,
    maxLines: maxLines,
    overflow: overflow,
    textScaler: textScaler,
  );
}

/// The controller of a field that sends messages, with emoji in colour while
/// they are typed. See [emojiSpans].
class EmojiEditingController extends TextEditingController {
  EmojiEditingController({super.text});

  /// Parts of [text] with a look of their own, in order and not overlapping.
  @protected
  List<(TextRange, TextStyle)> get marks => const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    final looks = [
      for (final (range, look) in marks)
        // What is being composed has its own underline.
        if (range.end <= composing.start || range.start >= composing.end)
          (range, look),
      if (!composing.isCollapsed)
        (composing, const TextStyle(decoration: TextDecoration.underline)),
    ]..sort((a, b) => a.$1.start.compareTo(b.$1.start));

    final children = <InlineSpan>[];
    var done = 0;
    for (final (range, look) in looks) {
      if (range.start > done) {
        children.addAll(emojiSpans(text.substring(done, range.start)));
      }
      children.addAll(emojiSpans(range.textInside(text), style: look));
      done = range.end;
    }
    if (done < text.length || children.isEmpty) {
      children.addAll(emojiSpans(text.substring(done)));
    }
    return TextSpan(style: style, children: children);
  }
}
