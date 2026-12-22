// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/emoji_data.dart';
import 'package:hardline/features/chat/emoji_shortcodes.dart';

TextEditingValue _at(String text, [int? caret]) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: caret ?? text.length),
);

void main() {
  group('emojiQuery', () {
    ({String query, int start})? query(String text) =>
        emojiQuery(text, text.length);

    test('starts with two characters after a colon', () {
      expect(query(':s'), isNull);
      expect(query(':sm'), (query: 'sm', start: 0));
      expect(query('hey :Smi'), (query: 'smi', start: 4));
      expect(query('(:+1'), (query: '+1', start: 1));
      expect(query('😄:smi'), (query: 'smi', start: 2));
    });

    test('leaves times, smileys, addresses and scopes alone', () {
      for (final text in [
        '12:30',
        ':)',
        ':-)',
        ':D',
        'https://example.org',
        'localhost:8080',
        'std::map',
        ':smile: ',
        'grün:smi',
      ]) {
        expect(query(text), isNull, reason: text);
      }
    });

    test('is closed in code', () {
      expect(query('`a :smi'), isNull);
      expect(query('`a` :smi'), isNotNull);
      expect(query('``a ` :smi'), isNull);
      expect(query('```\n:smi'), isNull);
      expect(query('```\na\n```\n:smi'), isNotNull);
    });
  });

  group('suggestEmoji', () {
    List<String> names(String query) => [
      for (final found in suggestEmoji(query)) found.name,
    ];

    test('puts the exact name first, then beginnings', () {
      expect(names('smile').first, 'smile');
      expect(names('heart').first, 'heart');
      expect(names('smi').first, startsWith('smi'));
      expect(names('smi').length, 8);
    });

    test('lists an emoji once, with its other names', () {
      final found = suggestEmoji('thumbsup').single;
      expect(found.emoji, '👍');
      expect(found.others, ['+1']);
    });

    test('two characters only match beginnings', () {
      expect(names('pp'), isEmpty);
      expect(names('ppl'), contains('apple'));
    });
  });

  test('every emoji of the picker has a name that can be typed', () {
    for (final category in emojiCategories) {
      for (final entry in category.emoji) {
        final code = emojiShortcode(entry.emoji);
        expect(code, isNotNull, reason: entry.emoji);
        expect(emojiNamed(code!.substring(1, code.length - 1)), isNotNull);
      }
    }
    expect(emojiShortcode('👍\u{1F3FD}'), emojiShortcode('👍'));
  });

  test('applyEmoji adds a space unless there is one', () {
    expect(applyEmoji(text: 'a :smi', start: 2, cursor: 6, emoji: '😄'), (
      text: 'a 😄 ',
      cursor: 5,
    ));
    expect(applyEmoji(text: ':smi b', start: 0, cursor: 4, emoji: '😄'), (
      text: '😄 b',
      cursor: 3,
    ));
  });

  group('EmojiShortcodeFormatter', () {
    late EmojiShortcodeFormatter formatter;
    setUp(() => formatter = EmojiShortcodeFormatter(decorate: (e) => e));

    /// What is in the box after typing a colon behind [text].
    TextEditingValue close(String text) =>
        formatter.formatEditUpdate(_at(text), _at('$text:'));

    test('replaces a known name', () {
      expect(close('hey :smile'), _at('hey 😄'));
      expect(close(':tada'), _at('🎉'));
      expect(close(':Smile'), _at('😄'));
    });

    test('works in the middle of the text', () {
      expect(
        formatter.formatEditUpdate(_at('a :smile b', 8), _at('a :smile: b', 9)),
        _at('a 😄 b', 4),
      );
    });

    test('leaves unknown names, times and code alone', () {
      for (final text in [':foobar', '12:30', '1:100', '`:smile', 'a::smile']) {
        expect(close(text).text, '$text:', reason: text);
      }
    });

    test('leaves pasted text alone', () {
      expect(
        formatter.formatEditUpdate(_at(''), _at(':smile:')),
        _at(':smile:'),
      );
    });

    test('Backspace right after brings the text back, later it does not', () {
      final replaced = close('a :smile');
      expect(formatter.formatEditUpdate(replaced, _at('a ')), _at('a :smile:'));

      final again = close('a :smile');
      formatter.formatEditUpdate(again, _at('${again.text}!'));
      expect(formatter.formatEditUpdate(_at('${again.text}!'), again), again);
      expect(formatter.formatEditUpdate(again, _at('a ')), _at('a '));
    });
  });
}
