// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Writing emoji as `:name:` in the composer: which names there are, what to
// suggest while one is being typed, and turning a finished one into its emoji.
//
// The names are GitHub's, from the Markdown package, plus the ones its list is
// too old for.

import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md show emojis;

import 'emoji_data.dart';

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

const _emojis = {...md.emojis, ..._newer};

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
/// may not follow a letter, a digit, a slash or another colon, so that `12:30`
/// and `std::map` do not either.
({String query, int start})? emojiQuery(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  final match = _open.firstMatch(text.substring(0, cursor));
  if (match == null || _inCode(text, match.start)) return null;
  return (query: match[1]!.toLowerCase(), start: match.start);
}

final _open = RegExp(
  r'(?<![\p{L}\p{N}:/]):([a-z0-9_+-]{2,})$',
  caseSensitive: false,
  unicode: true,
);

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

/// The text after accepting [emoji] for the `:…` from [start] to [cursor].
///
/// Followed by a space, unless there is one already.
({String text, int cursor}) applyEmoji({
  required String text,
  required int start,
  required int cursor,
  required String emoji,
}) {
  final spaced = text.startsWith(' ', cursor);
  return (
    text: text.replaceRange(start, cursor, spaced ? emoji : '$emoji '),
    cursor: start + emoji.length + 1,
  );
}

/// Turns `:name:` into its emoji as the second colon is typed, and back again
/// when the very next thing is a Backspace.
///
/// Only typing does it. Text that is pasted, or put in by the app, stays as it
/// is.
class EmojiShortcodeFormatter extends TextInputFormatter {
  EmojiShortcodeFormatter({required this.decorate});

  /// Puts the chosen skin tone on an emoji.
  final String Function(String emoji) decorate;

  /// The last replacement, for as long as nothing else has changed the text.
  ({TextEditingValue typed, String text, int start, int end})? _last;

  static final _closed = RegExp(
    r'(?<!:):([a-z0-9_+-]+):$',
    caseSensitive: false,
  );

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final last = _last;
    // Moving the caret is not an edit, and comes through here too.
    if (newValue.text == oldValue.text) return newValue;
    _last = null;

    if (last != null &&
        oldValue.text == last.text &&
        oldValue.selection == TextSelection.collapsed(offset: last.end) &&
        newValue.text == last.text.replaceRange(last.start, last.end, '')) {
      return last.typed;
    }
    return _replace(oldValue, newValue) ?? newValue;
  }

  TextEditingValue? _replace(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final caret = newValue.selection.baseOffset;
    if (!newValue.selection.isCollapsed || caret < 1) return null;
    // Exactly one colon more than before, right before the caret.
    final text = newValue.text;
    if (text.codeUnitAt(caret - 1) != 0x3A ||
        oldValue.text != text.replaceRange(caret - 1, caret, '')) {
      return null;
    }

    final match = _closed.firstMatch(text.substring(0, caret));
    if (match == null) return null;
    final name = match[1]!;
    final start = match.start;
    // `1:100:` is a scale or a time, not a hundred points.
    if (start > 0 && _digits.hasMatch(name) && _digit(text, start - 1)) {
      return null;
    }
    final emoji = emojiNamed(name);
    if (emoji == null || _inCode(text, start)) return null;

    final shown = decorate(emoji);
    final end = start + shown.length;
    final replaced = text.replaceRange(start, caret, shown);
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

  static final _digits = RegExp(r'^\d+$');

  static bool _digit(String text, int at) {
    final unit = text.codeUnitAt(at);
    return unit >= 0x30 && unit <= 0x39;
  }
}

/// Whether [at] is inside Markdown code: a fenced block that is still open
/// there, or a run of backticks not closed yet on the same line.
bool _inCode(String text, int at) {
  final lines = text.substring(0, at).split('\n');
  String? fence;
  for (final line in lines.take(lines.length - 1)) {
    final mark = _fence.firstMatch(line)?[1];
    if (mark == null) continue;
    if (fence == null) {
      fence = mark;
    } else if (mark.startsWith(fence)) {
      fence = null;
    }
  }
  if (fence != null) return true;

  int? open;
  for (final run in _backticks.allMatches(lines.last)) {
    final length = run.end - run.start;
    if (open == null) {
      open = length;
    } else if (open == length) {
      open = null;
    }
  }
  return open != null;
}

final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final _backticks = RegExp('`+');
