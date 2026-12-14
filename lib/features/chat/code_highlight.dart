// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/painting.dart';
import 'package:re_highlight/languages/all.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';

/// Syntax highlighting for code blocks in messages, through `re_highlight`
/// (highlight.js's grammars in Dart).
///
/// A block that names its language (` ```dart `, sent as
/// `<code class="language-dart">`) is highlighted as that. One that does not
/// is guessed among a short list of common languages, and only when short:
/// guessing runs every grammar on the text, and a long log pasted into a
/// chat is neither worth that nor helped by it.
final Highlight _highlight = Highlight()
  ..registerLanguages(builtinAllLanguages);

/// Languages a block without a name may be guessed as.
const _guessable = [
  'bash',
  'c',
  'cpp',
  'csharp',
  'css',
  'dart',
  'go',
  'java',
  'javascript',
  'json',
  'kotlin',
  'nix',
  'python',
  'rust',
  'sql',
  'typescript',
  'xml',
  'yaml',
];

/// Longest unnamed block that is still guessed at.
const _maxGuessLength = 3000;

/// Insertion-ordered, so the first key is the least recently used.
final _cache = <(String, String?, bool), TextSpan?>{};

/// [code] as coloured spans on top of [base], or null to draw it plain:
/// an unknown language, a failed guess, or nothing worth colouring.
TextSpan? highlightCode(
  String code,
  String? language, {
  required TextStyle base,
  required bool dark,
}) {
  final key = (code, language, dark);
  if (_cache.containsKey(key)) {
    final hit = _cache.remove(key);
    return _cache[key] = hit;
  }
  final span = _compute(code, language, base: base, dark: dark);
  _cache[key] = span;
  if (_cache.length > 200) _cache.remove(_cache.keys.first);
  return span;
}

TextSpan? _compute(
  String code,
  String? language, {
  required TextStyle base,
  required bool dark,
}) {
  try {
    final HighlightResult result;
    if (language != null && _highlight.getLanguage(language) != null) {
      result = _highlight.highlight(code: code, language: language);
    } else if (language == null && code.length <= _maxGuessLength) {
      final guess = _highlight.highlightAuto(code, _guessable);
      // highlight.js's own threshold for "this is probably not code".
      if (guess.relevance < 5) return null;
      result = guess;
    } else {
      return null;
    }
    final theme = {...(dark ? atomOneDarkTheme : atomOneLightTheme)};
    // The block brings its own background; the theme's would be a box in
    // a box.
    theme['root'] = TextStyle(color: base.color);
    final renderer = TextSpanRenderer(base, theme);
    result.render(renderer);
    return renderer.span;
  } catch (_) {
    return null;
  }
}

/// The language a `<code class="language-…">` names, if it names one.
String? languageOfClass(String? cls) {
  if (cls == null || !cls.startsWith('language-')) return null;
  final name = cls.substring('language-'.length).toLowerCase();
  return name.isEmpty ? null : name;
}
