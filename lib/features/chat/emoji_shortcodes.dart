// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Writing emoji as `:name:` in the composer: which names there are, what to
// suggest while one is being typed, and turning a finished one into its emoji.
//
// The names are GitHub's, from the Markdown package, plus the ones its list is
// too old for.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md show emojis;

import 'emoji_data.dart';
import 'markdown_format.dart';
import 'mentions.dart';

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
/// has to stand where a word can begin, with more than digits behind it, so
/// that `12:30`, `14 :10`, `std::map` and `"a":true` do not either: Enter would
/// pick an emoji instead of sending.
({String query, int start})? emojiQuery(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  final match = _open.firstMatch(text.substring(0, cursor));
  if (match == null || _isText(text, match.start)) {
    return null;
  }
  return (query: match[1]!.toLowerCase(), start: match.start);
}

/// Whether the colon at [at] is in an address, in code or in a command that
/// takes its text literally.
bool _isText(String text, int at) {
  final before = text.substring(0, at);
  return literalCommand.hasMatch(before) ||
      _address.hasMatch(before) ||
      // What is sent has no spaces in front, which would make it code.
      endsInMarkdownCode(before.trimLeft());
}

final _address = RegExp(
  r'(://|(?<![\p{L}\p{N}])www\.)(?:[^\s()\[\]{}<>]|\([^\s()]*\)|\[[^\s\[\]]*\]|[(\[{])*$',
  caseSensitive: false,
  unicode: true,
);

final _open = RegExp(
  '$_wordStart:(?![0-9]+\$)([a-z0-9_+-]{2,})\$',
  caseSensitive: false,
  unicode: true,
);

final _closed = RegExp(
  '$_before:([a-z0-9_+-]+):',
  caseSensitive: false,
  unicode: true,
);

/// The finished names in [text] that are known. One may follow right behind
/// another, whose last colon is not in its way.
Iterable<Match> _finished(String text) sync* {
  for (var at = 0; ;) {
    final next = at > 0 ? _name.matchAsPrefix(text, at) : null;
    final match = next != null && emojiNamed(next[1]!) != null
        ? next
        : _closed
              .allMatches(text, at)
              .where((match) => emojiNamed(match[1]!) != null)
              .firstOrNull;
    if (match == null) return;
    yield match;
    at = match.end;
  }
}

final _name = RegExp(':([a-z0-9_+-]+):', caseSensitive: false);

/// A time or a price rather than a name: `시간:10`.
const _digits = r':[0-9]+(?::|$)';

/// Where a word can begin: at the start, after a space, an opening bracket, a
/// Markdown mark that does not close or an emoji, and anywhere in a script
/// without spaces.
const _wordStart =
    r'(?<=^|[\s(\[{]|(?<![\p{L}\p{M}\p{N}][*_~|]{0,3})[*_~|]|[\p{Extended_Pictographic}\u{200D}\u{FE0F}]'
    '|[\\u{1F3FB}-\\u{1F3FF}\\u{1F1E6}-\\u{1F1FF}]|$unspacedScript(?!$_digits))';

/// What may not come before the first colon of a finished name: the end of a
/// word, unless it is of a script that puts no space after one, and the
/// backslash that keeps Markdown from reading the colon. The marks that end an
/// emoji are no part of a word. Nor may it be a slice in code: `list[:end:2]`.
const _before =
    r'(?<![\p{L}\p{N}_)\]]\[)'
    '(?<!(?!$unspacedScript(?!$_digits)|[\\u{FE0F}\\u{20E3}])'
    '[\\p{L}\\p{M}\\p{N}:/\\\\])';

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
/// Followed by a space at the end and before a word. Not inside Markdown marks
/// or brackets, as in `**:smi**`: marks after a space close nothing.
({String text, int cursor}) applyEmoji({
  required String text,
  required int start,
  required int cursor,
  required String emoji,
}) {
  // Only what makes a name with the part before the caret. Anything else is a
  // word that was there already.
  final tail = _nameRest.matchAsPrefix(text, cursor)!;
  final whole = text.substring(start + 1, cursor) + tail[1]!;
  // A colon at the caret may as well begin the next name.
  final next = _name.matchAsPrefix(text, cursor)?[1];
  final end =
      emojiNamed(whole) == null || next != null && emojiNamed(next) != null
      ? cursor
      : tail.end;
  final rest = text.substring(end);
  final spaced = rest.startsWith(' ');
  final add =
      _wordAhead.hasMatch(rest) ||
      rest.isEmpty && !_openMark.hasMatch(text.substring(0, start));
  return (
    text: text.replaceRange(start, end, add ? '$emoji ' : emoji),
    cursor: start + emoji.length + (spaced || add ? 1 : 0),
  );
}

final _wordAhead = RegExp(r'^[\p{L}\p{N}]', unicode: true);
final _openMark = RegExp(r'[(\[{*_~|]$');
final _nameRest = RegExp('([a-z0-9_+-]*):?', caseSensitive: false);

/// Turns `:name:` into its emoji as the second colon is typed, and back again
/// when the very next thing is a Backspace.
///
/// What typing does not catch, such as pasted text, [finish] does on sending.
class EmojiShortcodeFormatter extends TextInputFormatter {
  /// For the field of [controller].
  EmojiShortcodeFormatter({
    required TextEditingController controller,
    required this.decorate,
    this.candidates,
    this.reserved,
  }) {
    // Sending, an edit or a pick from a list set the text past [formatEditUpdate],
    // and moving the caret away ends it too.
    controller.addListener(() {
      if (controller.text.isEmpty) kept.clear();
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

  /// The people who can be mentioned. A name in one of theirs is left alone.
  final List<MentionCandidate> Function()? candidates;

  /// Whether a name in a text stands for something else, such as a room's own
  /// emoticon: as the text is sent, or as it may yet be while it is typed.
  final bool Function(String text, String name, {required bool sending})?
  reserved;

  /// The names a Backspace brought back, which stay names until the text is
  /// sent or emptied.
  Set<String> kept = {};

  /// The last replacement, for as long as nothing else has changed the text.
  ({TextEditingValue typed, String name, String text, int start, int end})?
  _last;

  /// [typed] with the names that are left turned into emoji, for sending. Names
  /// in [before], the message being edited as it was shown, stay: what older
  /// versions sent as emoji is one there, see `editableText`.
  String finish(String typed, {String before = ''}) {
    // As it is sent: four spaces in front would make it code.
    final text = typed.trim();
    if (literalCommand.hasMatch(text)) return text;

    final mentioned = _mentioned(text);
    final names = [
      for (final match in _finished(text))
        if (!mentioned(match) &&
            !kept.contains(match[0]) &&
            !_isReserved(text, match, sending: true) &&
            !before.contains(match[0]!) &&
            !_address.hasMatch(text.substring(0, match.start)))
          TextRange(start: match.start, end: match.end),
    ];
    var finished = text;
    for (final range in shownInMarkdown(text, names).reversed) {
      final name = text.substring(range.start + 1, range.end - 1);
      finished = finished.replaceRange(
        range.start,
        range.end,
        decorate(emojiNamed(name)!),
      );
    }
    return finished;
  }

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
      kept.add(last.name);
      return last.typed;
    }
    // An undo that puts a colon back is not one typed.
    if (_shortcutPressed) return newValue;
    return _replace(oldValue, newValue) ?? newValue;
  }

  bool _isReserved(String text, Match match, {required bool sending}) =>
      reserved?.call(text, match[1]!, sending: sending) ?? false;

  /// Tells whether a name in [text] is part of somebody mentioned there.
  bool Function(Match) _mentioned(String text) {
    final mentions = findMentions(text, candidates?.call() ?? const []);
    return (match) => mentions.any(
      (mention) => match.start < mention.end && match.end > mention.start,
    );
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
    // Exactly one colon more than before, right before the caret. A touch
    // keyboard may put it in place of the space it had added after the name.
    final text = newValue.text;
    if (text.codeUnitAt(caret - 1) != 0x3A ||
        !['', ' '].any(
          (was) => oldValue.text == text.replaceRange(caret - 1, caret, was),
        )) {
      return null;
    }

    final match = _finished(text.substring(0, caret)).lastOrNull;
    if (match == null || match.end != caret) return null;
    final start = match.start;
    if (_isText(text, start) ||
        _mentioned(text)(match) ||
        _isReserved(text, match, sending: false)) {
      return null;
    }
    final emoji = emojiNamed(match[1]!)!;

    final shown = decorate(emoji);
    final end = start + shown.length;
    final replaced = text.replaceRange(start, caret, shown);
    _last = (
      typed: TextEditingValue(text: text, selection: newValue.selection),
      name: match[0]!,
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
