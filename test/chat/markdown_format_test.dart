// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/markdown_format.dart';
import 'package:hardline/features/chat/matrix_html.dart';
import 'package:hardline/features/chat/mentions.dart';
import 'package:hardline/features/chat/message_content.dart';

const _fan = MentionCandidate(
  userId: '@fan:example.org',
  displayName: 'snake_case_fan',
);

String? md(String text) => markdownToMatrixHtml(text, candidates: [_fan]);

void main() {
  group('markdownToMatrixHtml', () {
    test('plain text stays plain', () {
      expect(md('hello'), isNull);
      expect(md('a & b < c'), isNull);
      // A single line break is a line break, and needs no HTML to say so.
      expect(md('one\ntwo'), isNull);
    });

    test('double dollars are maths, single dollars are money', () {
      expect(
        md(r'area is $$\pi r^2$$'),
        r'area is <span data-mx-maths="\pi r^2"><code>\pi r^2</code></span>',
      );
      expect(md(r'costs $5 or $10'), isNull);
    });

    test('emphasis, strikethrough and inline code', () {
      expect(
        md('**bold** _it_ ~~gone~~ `code`'),
        '<strong>bold</strong> <em>it</em> <del>gone</del> <code>code</code>',
      );
    });

    test('headings and paragraphs', () {
      expect(md('# Title\ntext'), '<h1>Title</h1><p>text</p>');
      expect(md('one\n\ntwo'), '<p>one</p><p>two</p>');
    });

    test('line breaks inside a paragraph become <br>', () {
      expect(md('**a**\nb'), '<strong>a</strong><br>b');
    });

    test('lists, nested lists and task lists', () {
      expect(
        md('- a\n- b\n  - c'),
        '<ul><li>a</li><li>b<ul><li>c</li></ul></li></ul>',
      );
      expect(
        md('3. three\n4. four'),
        '<ol start="3"><li>three</li><li>four</li></ol>',
      );
      expect(
        md('- [x] done\n- [ ] todo'),
        '<ul><li>☑ done</li><li>☐ todo</li></ul>',
      );
    });

    test('code blocks keep their language and their line breaks', () {
      expect(
        md('```dart\nvoid main() {\n}\n```'),
        '<pre><code class="language-dart">void main() {\n}\n</code></pre>',
      );
    });

    test('quotes and GitHub alerts', () {
      expect(md('> a\n> b'), '<blockquote><p>a<br>b</p></blockquote>');
      expect(
        md('> [!WARNING]\n> careful'),
        '<blockquote><p><strong>Warning</strong></p><p>careful</p></blockquote>',
      );
    });

    test('tables', () {
      expect(
        md('| a | b |\n|---|---|\n| 1 | 2 |'),
        '<table><thead><tr><th>a</th><th>b</th></tr></thead>'
        '<tbody><tr><td>1</td><td>2</td></tr></tbody></table>',
      );
    });

    test('links, autolinks and images that are not on a homeserver', () {
      expect(md('[site](https://x.org)'), '<a href="https://x.org">site</a>');
      expect(
        md('see https://x.org'),
        'see <a href="https://x.org">https://x.org</a>',
      );
      expect(
        md('![cat](https://x.org/c.png)'),
        '<a href="https://x.org/c.png">cat</a>',
      );
      expect(
        md('![emote](mxc://x.org/abc)'),
        '<img src="mxc://x.org/abc" alt="emote">',
      );
    });

    test('rules, footnotes and spoilers', () {
      expect(md('---'), '<hr>');
      expect(md('a[^1]\n\n[^1]: note'), contains('<sup>1</sup>'));
      expect(md('a[^1]\n\n[^1]: note'), isNot(contains('#fn')));
      expect(md('||secret||'), '<span data-mx-spoiler="">secret</span>');
    });

    test('marks close and open beside an emoji', () {
      expect(
        md('||He dies!||😱'),
        '<span data-mx-spoiler="">He dies!</span>😱',
      );
      expect(md('**Hi!**😄'), '<strong>Hi!</strong>😄');
      expect(md('_foo_😄'), '<em>foo</em>😄');
      const spoiler = '<span data-mx-spoiler="">';
      expect(
        md('||**He dies**||😱'),
        '$spoiler<strong>He dies</strong></span>😱',
      );
      expect(md('😱||**x**||'), '😱$spoiler<strong>x</strong></span>');
      expect(
        md('||a **b**😱||😱'),
        '${spoiler}a <strong>b</strong>😱</span>😱',
      );
      expect(
        md('**Hi!**😄 x 😄**yo!**'),
        '<strong>Hi!</strong>😄 x 😄<strong>yo!</strong>',
      );
      expect(
        md('||a!||😱 b 😱||c!||'),
        '${spoiler}a!</span>😱 b 😱${spoiler}c!</span>',
      );
      expect(md('2 * 3 = 6 *yes!*😄'), '2 * 3 = 6 <em>yes!</em>😄');
      expect(md('😄_foo_'), '😄<em>foo</em>');
      expect(md('😄**"a"**'), '😄<strong>"a"</strong>');
      expect(md('a**😄**b'), 'a<strong>😄</strong>b');
      expect(md('(**😄**)'), '(<strong>😄</strong>)');
      expect(md('**😄**😄'), '<strong>😄</strong>😄');
      expect(md('`!**😄`'), '<code>!**😄</code>');
      expect(
        md('||He dies!||1️⃣'),
        '<span data-mx-spoiler="">He dies!</span>1️⃣',
      );
      expect(md('1️⃣||(x)||'), '1️⃣<span data-mx-spoiler="">(x)</span>');
      expect(md('*️⃣*️⃣'), isNull);
      expect(md('**a** *️⃣ #️⃣'), '<strong>a</strong> *️⃣ #️⃣');
      expect(md('`1️⃣` 1\u{20E3}'), '<code>1️⃣</code> 1\u{20E3}');
      expect(
        md('<https://a.b/1️⃣>'),
        contains(Uri.encodeFull('https://a.b/1️⃣')),
      );
      expect(
        md('<https://a.b/!*😄>'),
        isNot(anyOf(contains('%EE%80%91'), contains('\u{E011}'))),
      );
    });

    test('no spoiler is lost to an emoji beside it', () {
      // With the name in place of the emoji, its colons keep the marks apart.
      const parts = ['**', '*', '_', '~~', '||', '||', 'a', ' ', '!', '(', 'E'];
      final random = Random(1);
      final spoiler = RegExp('data-mx-spoiler="">[^<]');
      var seen = 0;
      for (var i = 0; i < 5000; i++) {
        final text = [
          for (var n = 0; n < 8; n++) parts[random.nextInt(parts.length)],
        ].join();
        if (!spoiler.hasMatch(md(text.replaceAll('E', ':x:')) ?? '')) continue;
        seen++;
        expect(
          md(text.replaceAll('E', '😱')),
          contains('data-mx-spoiler'),
          reason: text,
        );
      }
      expect(seen, greaterThan(50));
    });

    test('the SDK gets a space between a mark and an emoji', () {
      expect(spaceMarksFromEmoji('/me ||Oh!||😱'), '/me ||Oh!|| 😱');
      expect(spaceMarksFromEmoji('**Oh!**1️⃣'), '**Oh!** 1️⃣');
      expect(spaceMarksFromEmoji('/plain **Oh!**😱'), '/plain **Oh!**😱');
      expect(spaceMarksFromEmoji('**😄** 😄'), '**😄** 😄');
      expect(spaceMarksFromEmoji('!**a😄**!'), '!**a😄**!');
      for (final (typed, sent) in [
        ('||a||😱', '||a|| 😱'),
        ('2*3 ||B (*d*) a!||😱', '2*3 ||B (*d*) a!|| 😱'),
        ('/me 😄_x', '/me 😄_x'),
        ('/me _a_b_😄_', '/me _a_b_😄_'),
        ('_a_😄 _b_', '_a_ 😄 _b_'),
        ('//||a!||😱', '//||a!|| 😱'),
        ('geht`s\n\n||a!||😱 it`s', 'geht`s\n\n||a!|| 😱 it`s'),
        ('```\n||a!||😱\n\n||a!||😱\n```', '```\n||a!||😱\n\n||a!||😱\n```'),
        ('/myroomnick _x_😎', '/myroomnick _x_😎'),
        ('/me https://x.org/_a_😄', '/me https://x.org/_a_😄'),
        ('[a](https://x.org/_a_😄) _b_😄', '[a](https://x.org/_a_😄) _b_ 😄'),
        ('||https://x.org||😱', '||https://x.org|| 😱'),
        ('||b😱||**c**', '||b😱||**c**'),
        ('😱||a||', '😱 ||a||'),
        ('||**He dies**||😱', '||**He dies**|| 😱'),
        ('2 * 3 = 6 *yes!*😄', '2 * 3 = 6 *yes!* 😄'),
        ('😱||(he dies)||', '😱 ||(he dies)||'),
        ('😱||**x**||', '😱 ||**x**||'),
        ('press *️⃣9️⃣*️⃣', 'press *️⃣9️⃣*️⃣'),
        ('_b_😄 `**!**😄`', '_b_ 😄 `**!**😄`'),
      ]) {
        expect(spaceMarksFromEmoji(typed), sent);
      }
      expect(spaceMarksFromEmoji('!**😄**😄'), '!**😄**😄');
    });

    test('a text the package fails on goes out as it is', () {
      expect(md(r'[C: :x:\'), isNull);
    });

    test('emoji names are left as typed: the composer has replaced them', () {
      expect(markdownToMatrixHtml(':rocket:'), isNull);
    });

    test('inline HTML is allowed, but only the Matrix subset', () {
      expect(md('<u>under</u>'), '<u>under</u>');
      expect(md('x<script>alert(1)</script>'), 'x');
      expect(md('<a href="javascript:alert(1)">x</a>'), '<a>x</a>');
    });

    test('mentions become links and survive Markdown', () {
      expect(
        md('hi @snake_case_fan'),
        'hi <a href="https://matrix.to/#/%40fan%3Aexample.org">@snake_case_fan</a>',
      );
      // Inside code a mention is only characters.
      expect(md('`@snake_case_fan`'), '<code>@snake_case_fan</code>');
    });
  });

  group('textMessageContent', () {
    test('sends the Markdown as body and the HTML alongside', () {
      final content = textMessageContent('**hi**');
      expect(content['body'], '**hi**');
      expect(content['format'], 'org.matrix.custom.html');
      expect(content['formatted_body'], '<strong>hi</strong>');
    });

    test('@room is a room mention', () {
      expect(textMessageContent('@room look')['m.mentions'], {'room': true});
      expect(
        textMessageContent('mail@room.org').containsKey('m.mentions'),
        isFalse,
      );
    });
  });

  group('sanitizeMatrixHtml', () {
    String clean(String html) => serializeFragment(parseMatrixHtml(html));

    test('drops the reply fallback and dangerous tags with their content', () {
      expect(
        clean('<mx-reply><blockquote>old</blockquote></mx-reply>new'),
        'new',
      );
      expect(clean('<style>p{}</style><p>x</p>'), '<p>x</p>');
    });

    test('unwraps unknown tags but keeps their text', () {
      expect(clean('<article><b>x</b></article>'), '<b>x</b>');
    });

    test('keeps only allowed attributes', () {
      expect(
        clean('<span data-mx-color="#ff0000" style="x" onclick="y">r</span>'),
        '<span data-mx-color="#ff0000">r</span>',
      );
      expect(clean('<code class="evil">x</code>'), '<code>x</code>');
      expect(
        clean('<code class="language-rust">x</code>'),
        '<code class="language-rust">x</code>',
      );
    });

    test('images only from the homeserver', () {
      expect(clean('<img src="https://tracker.example/p.gif" alt="hi">'), 'hi');
    });
  });
}
