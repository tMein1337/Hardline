// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Writing emoji as `:name:` in the composer: which names there are, what to
// suggest while one is being typed, and turning a finished one into its emoji.
//
// The names are GitHub's, from the Markdown package, plus the ones its list is
// too old for.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:markdown/markdown.dart' as md show emojis;

import 'emoji_data.dart';
import 'markdown_format.dart';
import 'mentions.dart' show unspacedScript;

/// An emoji offered for the `:…` being typed.
///
/// [name] is the one that matched, [others] what else the emoji goes by.
typedef EmojiSuggestion = ({String emoji, String name, List<String> others});

/// Emoji the picker offers that are newer than the package's list.
const _newer = {
  'heart_hands': '🫶',
  'melting_face': '🫠',
  'saluting_face': '🫡',
};

/// Every name to its emoji, spelled the way every platform draws it.
///
/// The package's list leaves the variation selector out in places, which shows
/// a plain symbol instead of the emoji, and has it in others where it breaks a
/// sequence apart.
final Map<String, String> _emojis = {
  for (final MapEntry(key: name, value: emoji) in {
    ...md.emojis,
    ..._newer,
  }.entries)
    name: _spelled(emoji),
};

String _spelled(String emoji) {
  final bare = emoji.replaceAll('\u{FE0F}', '');
  // A flag is two letters and nothing between them.
  if (_flag.hasMatch(bare)) return bare.replaceAll('\u{200D}', '');
  return bare.replaceAllMapped(_textByDefault, (m) => '${m[0]}\u{FE0F}');
}

final _flag = RegExp('^[\u{1F1E6}-\u{1F1FF}]', unicode: true);

/// What Unicode draws as text unless U+FE0F follows (emoji-test.txt).
final _textByDefault = RegExp(
  '['
  '#*0123456789©®‼⁉™ℹ↔↕↖↗↘↙↩↪⌨⏏⏭⏮⏯⏱⏲⏸⏹⏺Ⓜ▪▫▶'
  '◀◻◼☀☁☂☃☄☎☑☘☝☠☢☣☦☪☮☯☸☹☺♀♂♟♠♣♥♦♨♻♾⚒⚔⚕⚖⚗⚙⚛⚜'
  '⚠⚧⚰⚱⛈⛏⛑⛓⛩⛰⛱⛴⛷⛸⛹✂✈✉✌✍✏✒✔✖✝✡✳✴❄❇❣❤➡⤴⤵⬅⬆⬇〰〽'
  '㊗㊙🅰🅱🅾🅿🈂🈷🌡🌤🌥🌦🌧🌨🌩🌪🌫🌬🌶🍽🎖🎗🎙🎚🎛🎞🎟🏋🏌🏍🏎🏔🏕🏖🏗🏘🏙🏚🏛🏜'
  '🏝🏞🏟🏳🏵🏷🐿👁📽🕉🕊🕯🕰🕳🕴🕵🕶🕷🕸🕹🖇🖊🖋🖌🖍🖐🖥🖨🖱🖲🖼🗂🗃🗄🗑🗒🗓🗜🗝🗞'
  '🗡🗣🗨🗯🗳🗺🛋🛍🛎🛏🛠🛡🛢🛣🛤🛥🛩🛰🛳'
  ']',
  unicode: true,
);

/// The emoji called [name], without its colons, or null.
String? emojiNamed(String name) => _emojis[name.toLowerCase()];

/// [emoji] without skin tone and variation selector, to compare by.
String _bare(String emoji) => emoji.replaceAll(_dressing, '');

final _dressing = RegExp('[\u{FE0F}\u{1F3FB}-\u{1F3FF}]', unicode: true);

/// Every emoji, as [_bare] leaves it, to the names it goes by.
final Map<String, List<String>> _names = () {
  final names = <String, List<String>>{};
  for (final MapEntry(key: name, value: emoji) in _emojis.entries) {
    (names[_bare(emoji)] ??= []).add(name);
  }
  return names;
}();

/// The emoji the picker offers, which are the ones people mean most often.
final Set<String> _common = {
  for (final category in emojiCategories)
    for (final entry in category.emoji) _bare(entry.emoji),
};

/// What to type for [emoji], with its colons, or null when it has no name.
///
/// Of several names, the one the picker's own words for it agree with.
String? emojiShortcode(String emoji) {
  final names = _names[_bare(emoji)];
  if (names == null) return null;
  final words = emojiEntry(emoji)?.keywords.split(' ') ?? const [];
  final name = names.firstWhere(words.contains, orElse: () => names.first);
  return ':$name:';
}

/// The `:…` being typed at [cursor], or null if the caret is not in one.
///
/// It takes two characters, so that `:)` and `:D` open nothing, and the colon
/// has to stand where a word can begin, so that `12:30`, `std::map` and
/// `"a":true` do not either: Enter would pick an emoji instead of sending.
({String query, int start})? emojiQuery(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  final match = _open.firstMatch(text.substring(0, cursor));
  if (match == null || _isText(text, match.start)) {
    return null;
  }
  return (query: match[1]!.toLowerCase(), start: match.start);
}

/// Whether the colon at [at] is in an address or in code.
bool _isText(String text, int at) {
  final before = text.substring(0, at);
  return _address.hasMatch(before) || endsInMarkdownCode(before);
}

final _address = RegExp(r'(://|www\.)\S*$', caseSensitive: false);

final _open = RegExp(
  '$_wordStart:([a-z0-9_+-]{2,})\$',
  caseSensitive: false,
  unicode: true,
);

final _closed = RegExp(
  '$_before:([a-z0-9_+-]+):',
  caseSensitive: false,
  unicode: true,
);

/// Where a word can begin: at the start, after a space, an opening bracket, a
/// Markdown mark or an emoji, and anywhere in a script without spaces.
const _wordStart =
    r'(?<=^|[\s(\[{*_~|]|[\p{Extended_Pictographic}\u{200D}\u{FE0F}]'
    '|[\\u{1F3FB}-\\u{1F3FF}\\u{1F1E6}-\\u{1F1FF}]|$unspacedScript)';

/// What may not come before the first colon of a finished name: the end of a word, unless it is
/// of a script that puts no space after one.
const _before = '(?<!(?!$unspacedScript)[\\p{L}\\p{N}:/])';

/// The emoji worth offering for [query], best first and each only once.
///
/// The exact name comes first, then names starting with [query], then names
/// containing it. A query of two characters only looks at the start: hardly
/// anybody typing `:pp` is after an apple.
List<EmojiSuggestion> suggestEmoji(String query, {int limit = 8}) {
  final needle = query.toLowerCase();
  if (needle.isEmpty) return const [];

  final found =
      <({int rank, bool common, String bare, EmojiSuggestion suggestion})>[];
  for (final MapEntry(key: bare, value: names) in _names.entries) {
    String? best;
    var bestRank = 3;
    for (final name in names) {
      final rank = name == needle
          ? 0
          : name.startsWith(needle)
          ? 1
          : needle.length > 2 && name.contains(needle)
          ? 2
          : 3;
      if (rank < bestRank) {
        best = name;
        bestRank = rank;
      }
    }
    if (best == null) continue;
    found.add((
      rank: bestRank,
      common: _common.contains(bare),
      bare: bare,
      suggestion: (
        emoji: _emojis[best]!,
        name: best,
        others: [
          for (final name in names)
            if (name != best) name,
        ],
      ),
    ));
  }

  found.sort((a, b) {
    if (a.rank != b.rank) return a.rank - b.rank;
    if (a.common != b.common) return a.common ? -1 : 1;
    final byLength = a.suggestion.name.length - b.suggestion.name.length;
    if (byLength != 0) return byLength;
    return a.suggestion.name.compareTo(b.suggestion.name);
  });
  return [for (final entry in found.take(limit)) entry.suggestion];
}

/// The text after accepting [emoji] for the `:…` from [start] to [cursor], and
/// for what is left of the name behind the caret.
///
/// Followed by a space, unless there is one already.
({String text, int cursor}) applyEmoji({
  required String text,
  required int start,
  required int cursor,
  required String emoji,
}) {
  // Only what makes a name with the part before the caret. Anything else is a
  // word that was there already.
  final rest = _nameRest.matchAsPrefix(text, cursor)!;
  final whole = text.substring(start + 1, cursor) + rest[1]!;
  final end = emojiNamed(whole) == null ? cursor : rest.end;
  final spaced = text.startsWith(' ', end);
  return (
    text: text.replaceRange(start, end, spaced ? emoji : '$emoji '),
    cursor: start + emoji.length + 1,
  );
}

final _nameRest = RegExp('([a-z0-9_+-]*):?', caseSensitive: false);

/// [body] as it was shown, when names were still turned into emoji on sending.
///
/// Such a message has `:rocket:` in its body and the emoji only in [html].
/// Loaded for an edit as it is, it would lose the emoji.
String withSentEmoji(String body, String? html) {
  if (html == null || !body.contains(':')) return body;
  final shown = _textOutsideCode(html);
  final named = {for (final name in _namesIn(body)) _emojis[name]!};
  if (named.isEmpty) return body;

  // The names, and the same emoji where they were typed as such. The longest
  // first, as some are the beginning of others.
  final spellings = [for (final emoji in named) _anySpelling(emoji)]
    ..sort((a, b) => b.length.compareTo(a.length));
  final tokens = RegExp(
    '$_linkTarget|:([a-z0-9_+-]+)(?=:)|(${spellings.join('|')})',
    unicode: true,
  );
  final sent = <TextRange>[];
  for (var at = 0; at < body.length;) {
    final match = tokens.allMatches(body, at).firstOrNull;
    if (match == null) break;
    final name = match[1];
    final known = name != null && _emojis.containsKey(name);
    if (known || match[2] != null) {
      sent.add(
        TextRange(start: match.start, end: known ? match.end + 1 : match.end),
      );
    }
    // The colon behind something that is no name may begin one.
    at = known ? match.end + 1 : match.end;
  }

  // Each of them has its counterpart in the HTML, in the same order.
  final restored = StringBuffer();
  var copied = 0;
  var read = 0;
  for (final range in outsideMarkdownCode(body, sent)) {
    final written = range.textInside(body);
    final isName = written.startsWith(':');
    final emoji = isName
        ? _emojis[written.substring(1, written.length - 1)]!
        : written;
    final counterpart = RegExp(
      '${RegExp.escape(written)}|${_anySpelling(emoji)}',
      unicode: true,
    ).allMatches(shown, read).firstOrNull;
    if (counterpart == null) continue;
    read = counterpart.end;
    if (!isName || counterpart[0] == written) continue;
    restored
      ..write(body.substring(copied, range.start))
      ..write(emoji);
    copied = range.end;
  }
  return '$restored${body.substring(copied)}';
}

/// Where a Markdown link leads, which its HTML does not show.
const _linkTarget = r'(?<=\])\([^\s)]*';

/// The known names between colons in [body].
Iterable<String> _namesIn(String body) sync* {
  for (var at = body.indexOf(':'); at >= 0; at = body.indexOf(':', at + 1)) {
    final name = _name.matchAsPrefix(body, at + 1)?[0];
    if (name != null &&
        body.startsWith(':', at + 1 + name.length) &&
        _emojis.containsKey(name)) {
      yield name;
    }
  }
}

final _name = RegExp('[a-z0-9_+-]+');

/// What [html] says, without the message it quotes and without code.
String _textOutsideCode(String html) {
  final fragment = html_parser.parseFragment(html);
  for (final element in fragment.querySelectorAll('mx-reply, code')) {
    element.remove();
  }
  return fragment.text ?? '';
}

/// A pattern for [emoji] however it is joined and dressed, which has been done
/// in more than one way.
String _anySpelling(String emoji) => _bare(emoji)
    .replaceAll('\u{200D}', '')
    .runes
    .map((rune) => RegExp.escape(String.fromCharCode(rune)))
    .join('[\\u{FE0F}\\u{200D}\\u{1F3FB}-\\u{1F3FF}]*');

/// Turns `:name:` into its emoji as the character that completes it is typed,
/// mostly the second colon, and back again when the very next thing is a Backspace.
///
/// Only typing does it. Text that is pasted, or put in by the app, stays as it
/// is.
class EmojiShortcodeFormatter extends TextInputFormatter {
  /// For the field of [controller].
  EmojiShortcodeFormatter({
    required TextEditingController controller,
    required this.decorate,
  }) {
    // Sending, an edit or a pick from a list set the text past [formatEditUpdate],
    // and moving the caret away ends it too.
    controller.addListener(() {
      final last = _last;
      if (last != null &&
          (controller.text != last.text ||
              controller.selection !=
                  TextSelection.collapsed(offset: last.end))) {
        _last = null;
      }
    });
  }

  /// Puts the chosen skin tone on an emoji.
  final String Function(String emoji) decorate;

  /// The last replacement, for as long as nothing else has changed the text.
  ({TextEditingValue typed, String text, int start, int end})? _last;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final last = _last;
    // Moving the caret is not an edit, and comes through here too.
    if (newValue.text == oldValue.text) return newValue;
    _last = null;

    // With a modifier it is "delete word" or an undo, and means what it says.
    if (last != null &&
        !_modifierPressed &&
        newValue.text == last.text.replaceRange(last.start, last.end, '')) {
      return last.typed;
    }
    // An undo that puts a colon back is not one typed.
    if (_shortcutPressed) return newValue;
    return _replace(oldValue, newValue) ?? newValue;
  }

  static bool get _modifierPressed =>
      _shortcutPressed || HardwareKeyboard.instance.isAltPressed;

  /// Ctrl or Cmd. With Alt it is AltGr, which types.
  static bool get _shortcutPressed {
    final keyboard = HardwareKeyboard.instance;
    return (keyboard.isControlPressed || keyboard.isMetaPressed) &&
        !keyboard.isAltPressed;
  }

  TextEditingValue? _replace(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final caret = newValue.selection.baseOffset;
    if (!newValue.selection.isCollapsed || caret < 1) return null;
    // Exactly one character more than before, right before the caret.
    final text = newValue.text;
    if (oldValue.text != text.replaceRange(caret - 1, caret, '')) return null;

    final match = _closed
        .allMatches(text)
        .where((match) => match.start < caret && match.end >= caret)
        .firstOrNull;
    if (match == null) return null;
    final start = match.start;
    final emoji = emojiNamed(match[1]!);
    if (emoji == null || _isText(text, start)) {
      return null;
    }

    final shown = decorate(emoji);
    final end = start + shown.length;
    final replaced = text.replaceRange(start, match.end, shown);
    _last = (
      typed: TextEditingValue(text: text, selection: newValue.selection),
      text: replaced,
      start: start,
      end: end,
    );
    return TextEditingValue(
      text: replaced,
      selection: TextSelection.collapsed(offset: end),
    );
  }
}
