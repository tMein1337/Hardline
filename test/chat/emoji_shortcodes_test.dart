// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/emoji_data.dart';
import 'package:hardline/features/chat/emoji_shortcodes.dart';
import 'package:hardline/features/chat/mentions.dart';

TextEditingValue _at(String text, [int? caret]) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: caret ?? text.length),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('emojiQuery', () {
    ({String query, int start})? query(String text) =>
        emojiQuery(text, text.length);

    test('starts with the first character after a colon', () {
      expect(query(':'), isNull);
      expect(query(':s'), (query: 's', start: 0));
      expect(query(':sm'), (query: 'sm', start: 0));
      expect(query('hey :Smi'), (query: 'smi', start: 4));
      expect(query('(:+1'), (query: '+1', start: 1));
      expect(query('😄:smi'), (query: 'smi', start: 2));
      expect(query('👍🏽:smi'), (query: 'smi', start: 4));
      expect(query('❤️:smi'), (query: 'smi', start: 2));
      expect(query('すごい:smi'), (query: 'smi', start: 3));
      expect(query('a\n:smi'), (query: 'smi', start: 2));
    });

    test('leaves times, addresses and scopes alone', () {
      for (final text in [
        '12:30',
        ':)',
        ':-)',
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
    // Inside marks, which a space would keep from closing.
    for (final (before, after) in [('**', '**'), ('||', '||'), ('||', '')]) {
      expect(
        applyEmoji(text: '$before:smi$after', start: 2, cursor: 6, emoji: '😄'),
        (text: '$before😄$after', cursor: 4),
      );
    }
    // The caret before another name.
    expect(applyEmoji(text: ':smile:tada:', start: 0, cursor: 6, emoji: '😄'), (
      text: '😄:tada:',
      cursor: 2,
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

  group('EmojiShortcodeFormatter', () {
    late TextEditingController controller;
    late EmojiShortcodeFormatter formatter;
    setUp(() {
      controller = TextEditingController();
      formatter = EmojiShortcodeFormatter(
        controller: controller,
        decorate: (emoji) => emoji,
        reserved: (text, name, {required sending}) =>
            name == 'heart' && (!sending || text.startsWith('/me')),
        candidates: () => const [
          MentionCandidate(userId: '@a:x', displayName: 'Al :rocket:'),
        ],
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
      expect(emojiQuery('**Status**:ok', 13), isNull);
      expect(emojiQuery('**:ok', 5), isNotNull);
      expect(close('@Al :rocket').text, '@Al :rocket:');
      for (final labelled in [
        'see [docs][:book:]\n\n[:book:]: http://a.b',
        'a[^:x:]\n\n[^:x:]: b',
      ]) {
        expect(formatter.finish(labelled), labelled);
      }
      expect(formatter.finish('a[:end:2] y[0][:id:]'), 'a[:end:2] y[0][:id:]');
      expect(formatter.finish('see [:end:]'), 'see [🔚]');
      expect(formatter.finish(r'[C: :smile:\'), r'[C: 😄\');
      expect(close('❤️:smile').text, '❤️😄');
      expect(close('1️⃣:smile').text, '1️⃣😄');
      expect(close('हिन्दी:x').text, 'हिन्दी:x:');
      expect(close('cafe\u0301:x').text, 'cafe\u0301:x:');
      const al = [MentionCandidate(userId: '@a:x', displayName: 'Al :rocket:')];
      expect(isTypingMention('hi @al :roc', 11, al), isTrue);
      expect(isTypingMention('hi @al so :roc', 14, al), isFalse);
      expect(
        formatter.finish('![:tada: a](https://a.b/c.png)'),
        '![🎉 a](https://a.b/c.png)',
      );
      expect(close('비율:100').text, '비율:100:');
      expect(emojiQuery('시간:10', 5), isNull);
      expect(emojiQuery('14 :10', 6), isNull);
      expect(close('14 :100').text, '14 💯');
      expect(close('/plain :smile').text, '/plain :smile:');
      expect(emojiQuery('/plain :smi', 11), isNull);
      expect(close('/me :smile').text, '/me 😄');
      expect(close('/me :heart').text, '/me :heart:');
      expect(formatter.finish('/me :heart:'), '/me :heart:');
      expect(close('I :heart').text, 'I :heart:');
      expect(formatter.finish('I :heart:'), 'I ❤️');
      expect(close('    :smile').text, '    😄');
      expect(formatter.finish('    :smile:'), '😄');
      expect(close('a\n\n    :smile').text, 'a\n\n    :smile:');
      expect(formatter.finish('/home :tada:'), '/home 🎉');
      expect(emojiQuery('시간:sm', 5), isNotNull);
      expect(close('use `<code>` :smile').text, 'use `<code>` 😄');
      expect(close('a <code>x :smile').text, 'a <code>x :smile:');
      expect(close('<code>x</code> :smile').text, '<code>x</code> 😄');
      expect(close(r'\:smile').text, r'\:smile:');
      expect(
        close('```\necho `date\n```\n:smile').text,
        '```\necho `date\n```\n😄',
      );
      expect(close(r'\` :smile').text, r'\` 😄');
      expect(close('the ` key :smile').text, 'the ` key 😄');
      expect(close('costs 5`. ok :smile').text, 'costs 5`. ok 😄');
      expect(close('foo`:smile').text, 'foo`:smile:');
      expect(close('https://a.org/(x)-:new').text, 'https://a.org/(x)-:new:');
      expect(close('awww...:smile').text, 'awww...😄');
      expect(close('(https://x.org):smile').text, '(https://x.org)😄');
      expect(close('Jens` Auto :smile').text, 'Jens` Auto 😄');
      expect(close('it`s `code` :smile').text, 'it`s `code` 😄');
      expect(close('it`s `code :smile').text, 'it`s `code :smile:');
      expect(close('```\na\n\nb\n```\n:smile').text, '```\na\n\nb\n```\n😄');
      expect(close('すごい:smile').text, 'すごい😄');
      expect(close('some \$\$ :smile').text, 'some \$\$ 😄');
      expect(close('- a\n    - :smile').text, '- a\n    - 😄');
    });

    test('waits for the closing colon', () {
      controller.value = _at('::', 1);
      expect(edit(_at(':o:', 2)), _at(':o:', 2));
      // In place of the space a touch keyboard added.
      controller.value = _at(':smile ');
      expect(edit(_at(':smile:')), _at('😄'));
    });

    test('finish turns what is left, but not what is meant as a name', () {
      expect(
        formatter.finish(r'the `:tada:` \:tada: http://a/:tada:'),
        r'the `:tada:` \:tada: http://a/:tada:',
      );
      expect(formatter.finish('use `foo :smile:'), 'use `foo 😄');
      expect(
        formatter.finish('[a](http://b "x :tada:") **:smile:** :nope:'),
        '[a](http://b "x :tada:") **😄** :nope:',
      );
      for (final kept in [
        '<pre>:smile:</pre>',
        'a <code>x :smile:</code>',
        '/plain a :smile:',
      ]) {
        expect(formatter.finish(kept), kept);
      }
      expect(formatter.finish(':smile::tada: a:tada:'), '😄🎉 a:tada:');
      expect(formatter.finish('@Al :rocket: :rocket:'), '@Al :rocket: 🚀');
      expect(formatter.finish(':o: :x:', before: 'a :x:'), '⭕ :x:');

      controller.value = _at(':smile');
      controller.value = edit(_at(':smile:'));
      controller.value = edit(_at(''));
      expect(controller.text, ':smile:');
      expect(formatter.finish(controller.text), ':smile:');
      // Typing it again does not give up the first.
      controller.value = edit(_at(':smile: :smile'));
      controller.value = edit(_at(':smile: :smile:'));
      expect(controller.text, ':smile: 😄');
      expect(formatter.finish(controller.text), ':smile: 😄');
      controller.clear();
      expect(formatter.finish(':smile:'), '😄');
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
