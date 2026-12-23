// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/emoji_data.dart';
import 'package:hardline/features/chat/emoji_shortcodes.dart';

TextEditingValue _at(String text, [int? caret]) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: caret ?? text.length),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('emojiQuery', () {
    ({String query, int start})? query(String text) =>
        emojiQuery(text, text.length);

    test('starts with two characters after a colon', () {
      expect(query(':s'), isNull);
      expect(query(':sm'), (query: 'sm', start: 0));
      expect(query('hey :Smi'), (query: 'smi', start: 4));
      expect(query('(:+1'), (query: '+1', start: 1));
      expect(query('😄:smi'), (query: 'smi', start: 2));
      expect(query('👍🏽:smi'), (query: 'smi', start: 4));
      expect(query('❤️:smi'), (query: 'smi', start: 2));
      expect(query('すごい:smi'), (query: 'smi', start: 3));
      expect(query('a\n:smi'), (query: 'smi', start: 2));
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
        'f(x):int',
        '{"a":1234',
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
    // The caret before a word.
    expect(applyEmoji(text: ':tadworld', start: 0, cursor: 4, emoji: '🎉'), (
      text: '🎉 world',
      cursor: 3,
    ));
    // The caret inside a name.
    expect(applyEmoji(text: ':smile: b', start: 0, cursor: 4, emoji: '😄'), (
      text: '😄 b',
      cursor: 3,
    ));
  });

  test('names give the same emoji as the picker', () {
    for (final category in emojiCategories) {
      for (final entry in category.emoji) {
        final code = emojiShortcode(entry.emoji)!;
        expect(emojiNamed(code.substring(1, code.length - 1)), entry.emoji);
      }
    }
    expect(emojiNamed('technologist'), '🧑\u{200D}💻');
    expect(emojiNamed('eu'), '🇪🇺');
    expect(emojiNamed('european_union'), '🇪🇺');
  });

  test('a skin tone goes on one person, not on one of several', () {
    expect(withSkinTone('🧑‍💻', 1), '🧑\u{1F3FB}‍💻');
    final couple = emojiNamed('couple_with_heart_man_man')!;
    expect(withSkinTone(couple, 3), couple);
  });

  test('withSentEmoji restores what an older message showed', () {
    expect(withSentEmoji('go :rocket:', 'go 🚀'), 'go 🚀');
    expect(withSentEmoji('go :rocket:', null), 'go :rocket:');
    expect(
      withSentEmoji('**a** :rocket:', '<strong>a</strong> :rocket:'),
      '**a** :rocket:',
    );
    expect(
      withSentEmoji(
        '`:rocket:` gives :rocket:',
        '<code>:rocket:</code> gives 🚀',
      ),
      '`:rocket:` gives 🚀',
    );
    expect(
      withSentEmoji(
        ':rocket: ja',
        '<mx-reply><blockquote>:rocket:?</blockquote></mx-reply>🚀 ja',
      ),
      '🚀 ja',
    );
    expect(withSentEmoji('a:done:tada:', 'a:done🎉'), 'a:done🎉');
    // How the package spells this flag.
    expect(
      withSentEmoji('hi :gb:', 'hi \u{1F1EC}\u{FE0F}\u{200D}\u{1F1E7}'),
      'hi 🇬🇧',
    );
  });

  test('withSentEmoji goes by the order in the message', () {
    expect(
      withSentEmoji(
        ':rocket: https://a.b/:rocket:',
        '🚀 <a href="https://a.b/:rocket:">https://a.b/:rocket:</a>',
      ),
      '🚀 https://a.b/:rocket:',
    );
    expect(withSentEmoji(':man: :man_technologist:', '👨 👨‍💻'), '👨 👨‍💻');
    for (final link in [
      '[x]: https://a.b/:tada:\n\n',
      '[a](https://b "t :tada:") ',
      '<b title=":tada:">a</b> ',
    ]) {
      expect(withSentEmoji('$link:tada:', '<p>🎉</p>'), '$link🎉');
    }
    expect(withSentEmoji(':man::computer:', '👨💻'), '👨💻');
    expect(
      withSentEmoji('[a](https://b/:rocket:) :rocket:', '<a href="x">a</a> 🚀'),
      '[a](https://b/:rocket:) 🚀',
    );
    expect(
      withSentEmoji(r'🚀 \:rocket: :rocket:', '<b>🚀</b> :rocket: 🚀'),
      r'🚀 \:rocket: 🚀',
    );
  });

  group('EmojiShortcodeFormatter', () {
    late TextEditingController controller;
    late EmojiShortcodeFormatter formatter;
    setUp(() {
      controller = TextEditingController();
      formatter = EmojiShortcodeFormatter(
        controller: controller,
        decorate: (emoji) => emoji,
      );
    });

    /// An edit by the user, as the text field passes it on.
    TextEditingValue edit(TextEditingValue value) =>
        controller.value = formatter.formatEditUpdate(controller.value, value);

    /// What is in the box after typing a colon behind [text].
    TextEditingValue close(String text) {
      controller.value = _at(text);
      return edit(_at('$text:'));
    }

    test('replaces a known name', () {
      expect(close('hey :smile'), _at('hey 😄'));
      expect(close(':tada'), _at('🎉'));
      expect(close(':Smile'), _at('😄'));
      expect(close('🎉:smile'), _at('🎉😄'));
    });

    test('works in the middle of the text', () {
      controller.value = _at('a :smile b', 8);
      expect(edit(_at('a :smile: b', 9)), _at('a 😄 b', 4));
    });

    test('leaves unknown names, colons in text and code alone', () {
      for (final text in [
        ':foobar',
        '12:30',
        '1:100',
        'root:x',
        'a:key',
        'http://h:100',
        'a::smile',
        '`:smile',
        '`one\n:smile',
        '```\n:x',
        '```dart\na\n```dart\n:x',
        '> ```\n> a :x',
        '- ```\n  :x',
        'a\n\n    :x',
        'https://x.org/?tag=:new',
        'www.x.org/-:new',
      ]) {
        expect(close(text).text, '$text:', reason: text);
      }
    });

    test('goes on after code', () {
      expect(close('```a```\n:smile').text, '```a```\n😄');
      expect(close('```\na\n```\n:smile').text, '```\na\n```\n😄');
      expect(close('geht`s gut :smile').text, 'geht`s gut 😄');
      expect(close('`Widget`s :smile').text, '`Widget`s 😄');
      expect(close(r'\:smile').text, r'\:smile:');
      expect(close('Jens` Auto :smile').text, 'Jens` Auto 😄');
      expect(close('it`s `code` :smile').text, 'it`s `code` 😄');
      expect(close('it`s `code :smile').text, 'it`s `code :smile:');
      expect(close('```\na\n\nb\n```\n:smile').text, '```\na\n\nb\n```\n😄');
      expect(close('すごい:smile').text, 'すごい😄');
      expect(close('some \$\$ :smile').text, 'some \$\$ 😄');
      expect(close('- a\n    - :smile').text, '- a\n    - 😄');
    });

    test('replaces a name completed in the middle', () {
      controller.value = _at('a :smle:', 5);
      expect(edit(_at('a :smile:', 6)), _at('a 😄'));
      expect(edit(_at('a ')), _at('a :smile:', 6));

      controller.value = _at('smile: b', 0);
      expect(edit(_at(':smile: b', 1)), _at('😄 b', 2));
    });

    test('leaves pasted text alone', () {
      expect(edit(_at(':smile:')), _at(':smile:'));
    });

    test('Backspace right after brings the text back', () {
      close('a :smile');
      expect(edit(_at('a ')), _at('a :smile:'));
      expect(edit(_at('a :smile')), _at('a :smile'));
    });

    test('Backspace later deletes', () {
      close('a :smile');
      edit(_at('a 😄!'));
      edit(_at('a 😄'));
      expect(edit(_at('a ')), _at('a '));

      // Sent, and opened again for an edit.
      close(':smile');
      controller.clear();
      controller.value = _at('😄');
      expect(edit(_at('')), _at(''));
    });
  });
}
