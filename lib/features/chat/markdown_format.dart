// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// What the composer's text becomes on the wire: Markdown in, Matrix HTML out.
//
// The whole of GitHub-flavoured Markdown — headings, emphasis, strikethrough,
// inline code and fenced blocks with a language, quotes, ordered, unordered
// and task lists, tables, links, autolinks, images, rules, footnotes and
// GitHub's alert blocks — plus inline HTML and `||spoilers||`, which Element
// and most other clients send too, and `$$LaTeX$$`.
//
// Not `:shortcode:` emoji: the composer turns those into emoji itself, and one
// still there is meant as text.
//
// The body stays the text as typed. That is what clients without HTML show,
// and what this client loads back into the composer to edit.
import 'dart:convert' show HtmlEscape, HtmlEscapeMode;
import 'dart:ui' show TextRange;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:markdown/markdown.dart' as md;

import 'matrix_html.dart';
import 'mentions.dart';

/// `||hidden||` → `<span data-mx-spoiler>hidden</span>`.
class _SpoilerSyntax extends md.DelimiterSyntax {
  _SpoilerSyntax()
    : super(
        r'\|\|',
        requiresDelimiterRun: true,
        allowIntraWord: true,
        tags: [md.DelimiterTag('span', 2)],
      );

  @override
  Iterable<md.Node>? close(
    md.InlineParser parser,
    md.Delimiter opener,
    md.Delimiter closer, {
    required String tag,
    required List<md.Node> Function() getChildren,
  }) => [md.Element('span', getChildren())..attributes['data-mx-spoiler'] = ''];
}

/// `$$x^2$$` → `<span data-mx-maths="x^2"><code>x^2</code></span>`, the
/// Matrix way of sending LaTeX: clients that draw maths use the attribute,
/// the others show the code.
///
/// Double dollars only. A single `$` is too common in ordinary text
/// ("$5 or $10") to be read as maths without being asked.
class _MathsSyntax extends md.InlineSyntax {
  _MathsSyntax() : super(r'\$\$([^$\n]+?)\$\$', startCharacter: 0x24);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final tex = match[1]!.trim();
    parser.addNode(
      md.Element('span', [md.Element.text('code', tex)])
        ..attributes['data-mx-maths'] = tex,
    );
    return true;
  }
}

final _extensions = md.ExtensionSet(
  const [
    md.FencedCodeBlockSyntax(),
    md.TableSyntax(),
    md.UnorderedListWithCheckboxSyntax(),
    md.OrderedListWithCheckboxSyntax(),
    md.FootnoteDefSyntax(),
    md.AlertBlockSyntax(),
  ],
  [
    md.InlineHtmlSyntax(),
    md.StrikethroughSyntax(),
    md.AutolinkExtensionSyntax(),
  ],
);

/// Whether something written after [before] would be inside code: a code
/// block, or backticks that are open and may yet be closed.
bool endsInMarkdownCode(String before) {
  final (:code, :prose) = _textIn('$before$_codeMark');
  if (code.contains(_codeMark) || _openCodeTag.hasMatch(prose)) return true;

  // Backticks pair up within a paragraph. One after a letter opens nothing
  // before another, or before a full stop: in "geht`s" it stands for an
  // apostrophe. Nor does one before a space or behind a backslash.
  final text = before.replaceAll(_closedFence, '\n\n');
  final paragraph = text.substring(text.lastIndexOf(_blankLine) + 1);
  int? open;
  for (final run in _backticks.allMatches(paragraph)) {
    final length = run.end - run.start;
    if (open == length) {
      open = null;
    } else if (open == null &&
        _notCode.matchAsPrefix(paragraph, run.start) == null) {
      open = length;
    }
  }
  return open != null;
}

final _blankLine = RegExp(r'\n[ \t]*\n');
final _backticks = RegExp('`+');
final _notCode = RegExp(
  r'(?<=[\p{L}\p{N}])`+(?=[\p{L}.,;!?)])|`+(?=\s)|(?<=(?<!\\)\\)`(?!`)',
  unicode: true,
);

/// A whole fenced block, quoted or in a list or not.
final _closedFence = RegExp(
  r'^[ \t>*+-]*(`{3,}|~{3,})[^`\n]*\n(?:.*\n)*?[ \t>]*\1[`~]*[ \t]*$',
  multiLine: true,
);

/// Which of [ranges] of [text], in order and apart, are read as text: not code,
/// and not where a link leads, its title or an HTML tag.
///
/// Reads the text once however many there are.
List<TextRange> shownInMarkdown(String text, List<TextRange> ranges) {
  if (ranges.isEmpty) return const [];
  // What a reference or a footnote is called has to stay the same everywhere.
  final labels = {
    for (final match in _definition.allMatches(text)) match[1]!.toLowerCase(),
  };
  final named = [
    if (labels.isNotEmpty)
      for (final match in _label.allMatches(text))
        if (labels.contains(match[1]!.toLowerCase())) match,
  ];
  final marked = StringBuffer();
  var cursor = 0;
  for (final (index, range) in ranges.indexed) {
    marked
      ..write(text.substring(cursor, range.start))
      ..write('$_codeMark$index$_codeMark');
    cursor = range.end;
  }
  marked.write(text.substring(cursor));
  final shown = _textIn(
    '$marked',
  ).prose.replaceAll(_codeTags, '').replaceAll(_htmlTag, '');
  return [
    for (final (index, range) in ranges.indexed)
      if (shown.contains('$_codeMark$index$_codeMark') &&
          !named.any((m) => m.start < range.start && range.end < m.end))
        range,
  ];
}

final _definition = RegExp(r'^ {0,3}\[([^\[\]]+)\]:', multiLine: true);
final _label = RegExp(r'\[([^\[\]]+)\]');

const _codeMark = '\u{E010}';

/// Code written as HTML, which the Markdown package passes on as text.
final _codeTags = RegExp(
  r'<(code|pre)\b[^>]*>.*?</\1>',
  caseSensitive: false,
  dotAll: true,
);
final _openCodeTag = RegExp(
  r'<(code|pre)\b[^>]*>(?!.*</\1>)',
  caseSensitive: false,
  dotAll: true,
);
final _htmlTag = RegExp('</?[a-z][^<>]*>', caseSensitive: false);

/// What [text] shows, code and the rest apart.
({String code, String prose}) _textIn(String text) {
  final code = StringBuffer();
  final prose = StringBuffer();
  void read(md.Node node) {
    if (node is! md.Element) {
      prose.write(node.textContent);
    } else if (node.tag == 'code') {
      code.writeln(node.textContent);
    } else if (node.tag == 'img') {
      prose.write(node.attributes['alt'] ?? '');
    } else {
      node.children?.forEach(read);
    }
  }

  try {
    md.Document(
      extensionSet: _extensions,
      inlineSyntaxes: [_MathsSyntax()],
    ).parse(text).forEach(read);
  } on Error {
    // The package fails on some texts, such as `[a\`. That is no code.
    return (code: '', prose: text);
  }
  return (code: '$code', prose: '$prose');
}

/// Private-use characters around a mention's index while Markdown runs, so a
/// name like `@snake_case_fan` is not read as emphasis.
const _tokenStart = '';
const _tokenEnd = '';
final _token = RegExp('$_tokenStart(\\d+)$_tokenEnd');

/// Stands between a Markdown mark and an emoji while Markdown runs, see
/// [_render].
const _punctuation = '\u{2E42}\u{E011}\u{2E42}';

/// [text] with [separator] where a mark that opens or closes beside an emoji
/// would otherwise not be read as one.
String _separateMarks(String text, String separator) {
  final at = <int>{};
  // Each with where to put a separator once it turns out to be closed.
  final open = <({String run, int? before})>[];

  /// Closes the mark at [index] of [open], and drops those inside it.
  void close(int index) {
    if (open[index].before case final before?) at.add(before);
    open.length = index;
  }

  for (final match in _marksOrCode.allMatches(text)) {
    final group = match.namedGroup('marks');
    if (group == null) {
      // Code, or a mark behind a backslash. A blank line ends every mark.
      if (match[0]!.startsWith('\n')) open.clear();
      continue;
    }
    bool beside(RegExp before, RegExp after, {required bool left}) => left
        ? before.matchAsPrefix(text, match.start) != null
        : after.matchAsPrefix(text, match.end) != null;
    bool space(bool left) => beside(_spaceBefore, _spaceAfter, left: left);
    bool letter(bool left) => beside(_letterBefore, _letterAfter, left: left);
    bool emoji(bool left) => beside(_emojiBefore, _emojiAfter, left: left);

    if (space(true) && space(false)) continue;
    final runs = [for (final run in _run.allMatches(group)) run[0]!];
    final underscore = runs.first.startsWith('_');
    // Part of a word, as in snake_case.
    if (runs.length == 1 &&
        underscore &&
        letter(true) &&
        (letter(false) ||
            emoji(false) &&
                _closesLater.matchAsPrefix(text, match.end) != null)) {
      continue;
    }

    // Closes what is open, innermost first. The rest opens.
    var closed = 0;
    if (!space(true)) {
      // A spoiler closes whatever stray marks are in it.
      final spoiler = open.indexWhere((mark) => mark.run == '||');
      if (spoiler >= 0 && runs.contains('||')) {
        close(spoiler);
        closed = runs.indexOf('||') + 1;
      }
      for (final run in runs.skip(closed)) {
        // Not one from before the spoiler this is in.
        final index = open.lastIndexWhere(
          (mark) => mark.run == run || mark.run == '||',
        );
        if (index < 0 || open[index].run != run) break;
        close(index);
        closed++;
      }
    }
    // A single mark between an emoji and a letter is read rightly as it is,
    // but for the SDK's spoilers.
    bool needed(bool left) =>
        runs.length > 1 ||
        underscore ||
        runs.first == '||' ||
        !(letter(left) || emoji(left));
    if (closed < runs.length && !space(false)) {
      final before = closed == 0 && emoji(true) && needed(false);
      for (final run in runs.skip(closed)) {
        open.add((run: run, before: before ? match.start : null));
      }
    }
    if (closed == runs.length && emoji(false) && needed(true)) {
      at.add(match.end);
    }
  }

  final separated = StringBuffer();
  var copied = 0;
  for (final index in at.toList()..sort()) {
    separated
      ..write(text.substring(copied, index))
      ..write(separator);
    copied = index;
  }
  return '$separated${text.substring(copied)}';
}

/// Another `_` further on that closes, with none before it that opens.
final _closesLater = RegExp(r'(?:(?!\s_)[^\n])*?[^\s_]_(?=\s|$)');

/// Marks, or what hides them: code, an address, a backslash or a blank line.
final _marksOrCode = RegExp(
  r'\\.|(?<=^|\n)(?<fence>```|~~~)[^]*?(?:\n\k<fence>|$)'
  r'|(?<ticks>`+)(?!`)(?:(?!\n[ \t]*\n)[^])*?(?<!`)\k<ticks>(?!`)'
  r'|\n[ \t]*\n|://[^\s|]*|\]\([^\s)]*'
  r'|(?<marks>(?:[*_~]|\|\|)+)',
);
final _run = RegExp(r'\*+|_+|~+|\|\|');
final _spaceBefore = RegExp(r'(?<=^|\s)');
final _spaceAfter = RegExp(r'(?=$|\s)');
final _letterBefore = RegExp(r'(?<=[\p{L}\p{N}])', unicode: true);
final _letterAfter = RegExp(r'(?=[\p{L}\p{N}])', unicode: true);
final _emojiBefore = RegExp('(?<=$_emoji)', unicode: true);
final _emojiAfter = RegExp('(?=$_emoji)', unicode: true);

const _emoji =
    r'[\p{Extended_Pictographic}\u{200D}\u{FE0F}\u{1F1E6}-\u{1F1FF}'
    r'\u{1F3FB}-\u{1F3FF}\u{10FE00}-\u{10FEFF}]';

/// Emoji such as 1️⃣ and *️⃣, which are a character of their own with a key
/// around it. Private-use characters take their place while Markdown runs, or
/// two stars would be emphasis.
final _keycap = RegExp('([0-9#*])(\u{FE0F}?)\u{20E3}', unicode: true);
final _keycapToken = RegExp(
  '[\u{10FE00}-\u{10FEFF}]|%F4%8F%B[89AB]%[89AB][0-9A-F]',
  unicode: true,
);

String _hideKeycaps(String text) => text.replaceAllMapped(
  _keycap,
  (match) => String.fromCharCode(
    0x10FE00 + match[1]!.codeUnitAt(0) + (match[2]!.isEmpty ? 0 : 0x80),
  ),
);

/// The HTML for [text].
///
/// Whether marks beside an emoji open and close depends on taking it for a
/// letter, as the package does, or for punctuation: `a**😄**b` needs the one,
/// `||It ends!||😱` the other. Of the readings, the one that hides the most
/// spoilers and then leaves the fewest marks standing is what was meant.
String _render(String text) {
  final hidden = _hideKeycaps(text);
  final readings = {
    // First, as it wins a draw: read as a letter, an emoji between two spoilers
    // can make one of them.
    if (_marks.hasMatch(hidden)) _separateMarks(hidden, _punctuation),
    hidden,
    if (_marks.hasMatch(hidden)) ...{
      hidden.replaceAllMapped(
        _emojiRun,
        (match) => '$_punctuation${match[0]}$_punctuation',
      ),
    },
  };
  String? best;
  var spoilers = 0;
  var fewest = 0;
  for (final reading in readings) {
    final String html;
    try {
      html = _emojiAsWritten(
        md.markdownToHtml(
          reading,
          extensionSet: _extensions,
          inlineSyntaxes: [_MathsSyntax(), _SpoilerSyntax()],
        ),
      );
    } on Error {
      continue;
    }
    final left = _marks.allMatches(html).length;
    final hides = 'data-mx-spoiler'.allMatches(html).length;
    if (best == null ||
        hides > spoilers ||
        hides == spoilers && left < fewest) {
      best = html;
      spoilers = hides;
      fewest = left;
    }
  }
  // Where the package fails, the text goes out as it is.
  return best ?? const HtmlEscape(HtmlEscapeMode.element).convert(text);
}

final _marks = RegExp(r'[*_~|]');
final _emojiRun = RegExp('$_emoji+', unicode: true);

/// The commands that send what follows as it is.
final literalCommand = RegExp(
  r'^\s*/(plain|html|sendraw)\s',
  caseSensitive: false,
);

/// [text] for the SDK, which runs Markdown itself in captions, `/me` and
/// `/send`: a space does there what [_punctuation] does here. Other commands
/// take a name or the like, which stays as it is.
String spaceMarksFromEmoji(String text) =>
    text.startsWith('/') &&
        !text.startsWith('//') &&
        !markdownCommand.hasMatch(text)
    ? text
    : _emojiAsWritten(_separateMarks(_hideKeycaps(text), ' '));

/// The commands whose text the SDK reads as Markdown.
final markdownCommand = RegExp(r'^/(me|send)\s', caseSensitive: false);

/// Undoes [_hideKeycaps] and takes [_punctuation] out, in addresses as well.
String _emojiAsWritten(String html) => html
    .replaceAll(_punctuation, '')
    .replaceAll(Uri.encodeFull(_punctuation), '')
    .replaceAllMapped(_keycapToken, (match) {
      final encoded = match[0]!.startsWith('%');
      final token = encoded ? Uri.decodeFull(match[0]!) : match[0]!;
      final code = token.runes.first - 0x10FE00;
      final keycap =
          '${String.fromCharCode(code & 0x7F)}'
          '${code >= 0x80 ? '\u{FE0F}' : ''}\u{20E3}';
      return encoded ? Uri.encodeFull(keycap) : keycap;
    });

/// Tags that start a block. Line breaks next to them are layout, not text.
const _blockTags = {
  'p', 'div', 'blockquote', 'pre', 'ul', 'ol', 'li', 'table', 'thead', //
  'tbody', 'tr', 'th', 'td', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr',
  'details', 'summary', 'section', 'caption',
};

/// The `formatted_body` for [body], or null when plain text says it all.
///
/// [candidates] are the room's members: `@Name` for one of them becomes a
/// link to them, which every client draws as a pill.
String? markdownToMatrixHtml(
  String body, {
  List<MentionCandidate> candidates = const [],
}) {
  // The same matches `m.mentions` is built from, so a pill always pings.
  final used = <MentionCandidate>[];
  final source = StringBuffer();
  var cursor = 0;
  for (final mention in findMentions(body, candidates)) {
    var index = used.indexOf(mention.candidate);
    if (index < 0) {
      index = used.length;
      used.add(mention.candidate);
    }
    source
      ..write(body.substring(cursor, mention.start))
      ..write('$_tokenStart$index$_tokenEnd');
    cursor = mention.end;
  }
  source.write(body.substring(cursor));

  final rendered = _render(source.toString());

  final fragment = html_parser.parseFragment(rendered);
  _adapt(fragment, used, inCode: false);
  sanitizeMatrixHtml(fragment);
  _breakLines(fragment, inPre: false);
  _unwrapSingleParagraph(fragment);

  // Nothing but text, and the same text as typed: no reason to send HTML.
  final hasElements = fragment.nodes.any(
    (node) => node is dom.Element && node.localName != 'br',
  );
  if (!hasElements && fragment.text == body.replaceAll('\n', '')) {
    return null;
  }

  return serializeFragment(fragment).trim();
}

/// Rewrites the parts of the Markdown output Matrix has no HTML for.
void _adapt(
  dom.Node parent,
  List<MentionCandidate> used, {
  required bool inCode,
}) {
  for (final node in [...parent.nodes]) {
    if (node is dom.Text) {
      _restoreMentions(node, used, asText: inCode);
      continue;
    }
    if (node is! dom.Element) continue;

    final tag = node.localName;
    final cls = node.attributes['class'] ?? '';

    // Task lists: Matrix allows no form controls, so the box is a character.
    if (tag == 'input' && node.attributes['type'] == 'checkbox') {
      node.replaceWith(
        dom.Text(node.attributes.containsKey('checked') ? '☑ ' : '☐ '),
      );
      continue;
    }

    // GitHub's alerts (`> [!NOTE]`) become a quote with a bold title.
    if (tag == 'div' && cls.contains('markdown-alert')) {
      final quote = dom.Element.tag('blockquote');
      for (final child in [...node.nodes]) {
        if (child is dom.Element &&
            (child.attributes['class'] ?? '').contains(
              'markdown-alert-title',
            )) {
          final title = dom.Element.tag('strong')..text = child.text.trim();
          quote.append(dom.Element.tag('p')..append(title));
          continue;
        }
        quote.append(child);
      }
      node.replaceWith(quote);
      _adapt(quote, used, inCode: inCode);
      continue;
    }

    // Footnotes: the numbers are kept, the in-page jumps are not — a message
    // is not a page, and `#fn-1` would go nowhere.
    if (tag == 'a') {
      final href = node.attributes['href'] ?? '';
      if (cls.contains('footnote-backref')) {
        node.remove();
        continue;
      }
      if (href.startsWith('#')) {
        node.replaceWith(dom.Text(node.text));
        continue;
      }
    }
    if (tag == 'section' && cls.contains('footnotes')) {
      node.parentNode?.insertBefore(dom.Element.tag('hr'), node);
    }

    // An image in a message has to live on a homeserver (see matrix_html.dart),
    // so `![label](https://…)` is sent as a link to it instead.
    if (tag == 'img') {
      final src = node.attributes['src'] ?? '';
      if (!src.startsWith('mxc://')) {
        final link = dom.Element.tag('a')
          ..attributes['href'] = src
          ..text = node.attributes['alt']?.isNotEmpty == true
              ? node.attributes['alt']!
              : src;
        node.replaceWith(link);
        continue;
      }
    }

    _adapt(node, used, inCode: inCode || tag == 'code' || tag == 'pre');
  }
}

/// Turns mention tokens back into `@Name` — as a link, or as plain text
/// inside code, where a pill would change what the code says.
void _restoreMentions(
  dom.Text text,
  List<MentionCandidate> used, {
  required bool asText,
}) {
  final value = text.text;
  if (!value.contains(_tokenStart)) return;

  final parent = text.parentNode!;
  var last = 0;
  for (final match in _token.allMatches(value)) {
    final candidate = used[int.parse(match[1]!)];
    final label = '@${candidate.displayName}';
    parent.insertBefore(dom.Text(value.substring(last, match.start)), text);
    if (asText) {
      parent.insertBefore(dom.Text(label), text);
    } else {
      parent.insertBefore(
        dom.Element.tag('a')
          ..attributes['href'] =
              'https://matrix.to/#/${Uri.encodeComponent(candidate.userId)}'
          ..text = label,
        text,
      );
    }
    last = match.end;
  }
  parent.insertBefore(dom.Text(value.substring(last)), text);
  text.remove();
}

/// A single line break in chat means a line break, not the space Markdown
/// makes of it. Breaks next to a block are layout and are dropped; the rest
/// become `<br>`. Code blocks keep theirs.
void _breakLines(dom.Node parent, {required bool inPre}) {
  final nodes = [...parent.nodes];
  for (var i = 0; i < nodes.length; i++) {
    final node = nodes[i];
    if (node is dom.Element) {
      _breakLines(node, inPre: inPre || node.localName == 'pre');
      continue;
    }
    if (node is! dom.Text || inPre) continue;

    bool isBlock(dom.Node? n) =>
        n == null || (n is dom.Element && _blockTags.contains(n.localName));

    var value = node.text;
    if (isBlock(i == 0 ? null : nodes[i - 1])) {
      value = value.replaceFirst(RegExp(r'^\n+'), '');
    }
    if (isBlock(i == nodes.length - 1 ? null : nodes[i + 1])) {
      value = value.replaceFirst(RegExp(r'\n+$'), '');
    }
    if (value.isEmpty) {
      node.remove();
      continue;
    }
    if (!value.contains('\n')) {
      node.text = value;
      continue;
    }
    final lines = value.split('\n');
    for (var l = 0; l < lines.length; l++) {
      if (l > 0) parent.insertBefore(dom.Element.tag('br'), node);
      if (lines[l].isNotEmpty) parent.insertBefore(dom.Text(lines[l]), node);
    }
    node.remove();
  }
}

/// One paragraph and nothing else is sent without its `<p>`, the way every
/// other client sends a one-line message.
void _unwrapSingleParagraph(dom.DocumentFragment fragment) {
  final elements = fragment.nodes.whereType<dom.Element>().toList();
  final strayText = fragment.nodes.whereType<dom.Text>().any(
    (t) => t.text.trim().isNotEmpty,
  );
  if (elements.length != 1 || elements.single.localName != 'p' || strayText) {
    return;
  }
  final p = elements.single;
  fragment.nodes.removeWhere((n) => n is dom.Text);
  for (final child in [...p.nodes]) {
    fragment.insertBefore(child, p);
  }
  p.remove();
}
