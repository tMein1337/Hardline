// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// One or two letters standing in for a missing avatar.
///
/// Rune-based so emoji and non-Latin names are not split mid-character, which
/// `substring` would happily do.
String initialsOf(String name) {
  final words = name
      .split(RegExp(r'[\s_\-.]+'))
      .where((word) => word.isNotEmpty)
      .toList();

  if (words.isEmpty) return '?';
  if (words.length == 1) return _firstRunes(words.first, 2);
  return '${_firstRunes(words[0], 1)}${_firstRunes(words[1], 1)}';
}

String _firstRunes(String value, int count) {
  // Matrix ids and aliases start with a sigil that carries no meaning here.
  final trimmed = value.replaceFirst(RegExp(r'^[@#!+]'), '');
  if (trimmed.isEmpty) return '?';

  final runes = trimmed.runes.toList();
  final take = runes.length < count ? runes.length : count;
  return String.fromCharCodes(runes.take(take)).toUpperCase();
}

/// The floating layouts' initials, as the design has them: one letter for a
/// one-word name, first and last word's letters otherwise. Only spaces part
/// words, so "hardline-test" is one word.
String floatingInitialsOf(String name) {
  final words = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return '?';
  if (words.length == 1) return _lead(words.first);
  return '${_lead(words.first)}${_lead(words.last)}';
}

final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// The word's first letter or digit, so "(work)" gives "W"; a word without
/// any (an emoji) gives its first character.
String _lead(String word) {
  final runes = word.runes.toList();
  for (final rune in runes) {
    final char = String.fromCharCode(rune);
    if (_letter.hasMatch(char)) return char.toUpperCase();
  }
  return String.fromCharCode(runes.first);
}
