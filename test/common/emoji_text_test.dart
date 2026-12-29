// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/widgets/suggestion_card.dart';
import 'package:hardline/features/common/emoji_text.dart';

/// The parts of [spans] that are set in the emoji font.
List<String> _inEmojiFont(List<InlineSpan> spans) => [
  for (final span in spans.cast<TextSpan>())
    if (span.style?.fontFamily == 'Noto Color Emoji') span.text!,
];

String _joined(List<InlineSpan> spans) =>
    TextSpan(children: spans).toPlainText();

void main() {
  group('emojiSpans', () {
    test('sets emoji in the emoji font and leaves the text alone', () {
      const text = 'a ❤️ b ⚠️👍🏽 c';
      final spans = emojiSpans(text);
      expect(_inEmojiFont(spans), ['❤️', '⚠️', '👍🏽']);
      expect(_joined(spans), text);
    });

    test('keeps joined emoji, flags and keycaps whole', () {
      for (final emoji in [
        '❤️‍🔥',
        '🤷‍♂️',
        '🇩🇪',
        '1️⃣',
        '🏴󠁧󠁢󠁥󠁮󠁧󠁿',
        '☝🏽',
      ]) {
        expect(_inEmojiFont(emojiSpans('x$emoji y')), [emoji]);
      }
    });

    test('leaves digits and plain symbols in the text font', () {
      const text = '123 #* © ™ ▶ ❤';
      final spans = emojiSpans(text);
      expect(_inEmojiFont(spans), isEmpty);
      expect(_joined(spans), text);
    });

    test('draws plain symbols too where there is nothing but emoji', () {
      expect(_inEmojiFont(emojiSpans('❤', symbolsToo: true)), ['❤']);
      expect(_inEmojiFont(emojiSpans('+1', symbolsToo: true)), isEmpty);
    });

    test('keeps the rest of the style', () {
      const style = TextStyle(fontFamily: 'Arial', fontSize: 20);
      final spans = emojiSpans('a❤️', style: style).cast<TextSpan>();
      expect(spans.first.style, style);
      expect(spans.last.style!.fontSize, 20);
    });

    test('gives one empty span for no text', () {
      expect(_joined(emojiSpans('')), '');
      expect(emojiSpans(''), hasLength(1));
    });
  });

  test('a suggested name keeps its emoji in colour beside the match', () {
    final span = highlightMatch('❤️ Alice ☀️', start: 3, length: 2);
    expect(span.toPlainText(), '❤️ Alice ☀️');
    expect(_inEmojiFont(span.children!), ['❤️', '☀️']);
  });

  testWidgets('the message field colours emoji and underlines what is being '
      'composed', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    final controller = EmojiEditingController();
    addTearDown(controller.dispose);
    controller.value = const TextEditingValue(
      text: '❤️ abc ☀️',
      composing: TextRange(start: 3, end: 6),
    );
    final span = controller.buildTextSpan(
      context: context,
      withComposing: true,
    );
    expect(span.toPlainText(), '❤️ abc ☀️');
    expect(_inEmojiFont(span.children!), ['❤️', '☀️']);
    expect(
      [
        for (final child in span.children!.cast<TextSpan>())
          if (child.style?.decoration == TextDecoration.underline) child.text,
      ],
      ['abc'],
    );
  });
}
