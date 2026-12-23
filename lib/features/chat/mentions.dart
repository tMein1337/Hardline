// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Turning `@name` in the composer into a mention on the wire, and back.
//
// Kept pure and away from widgets so both halves can be tested without a
// homeserver: the same file decides what to send and what a received message
// means, which is the only way the two stay in agreement.

/// One person offered by the composer's `@` completion.
class MentionCandidate {
  const MentionCandidate({
    required this.userId,
    required this.displayName,
    this.avatarMxc,
  });

  final String userId;
  final String displayName;
  final String? avatarMxc;
}

/// The `@…` being typed at [cursor], or null if the caret is not in one.
///
/// Returns the query without its `@`, plus where it starts, so the caller can
/// replace exactly that run.
///
/// The rules are deliberately tight, because a completion popup that opens
/// when it was not wanted is worse than one that occasionally does not:
///
///  * the `@` must start a word — at the beginning of the text or after
///    whitespace, so an email address does not trigger it;
///  * the query runs to the caret and may not contain whitespace, so the popup
///    closes as soon as somebody types past the name rather than staying open
///    over the rest of the sentence;
///  * an empty query is still a match, so the list appears the moment `@` is
///    typed rather than after a letter.
({String query, int start})? mentionQuery(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;

  final upToCursor = text.substring(0, cursor);
  final at = upToCursor.lastIndexOf('@');
  if (at < 0) return null;

  if (at > 0 && !_isBoundary(upToCursor.codeUnitAt(at - 1))) return null;

  final query = upToCursor.substring(at + 1);
  if (query.contains(RegExp(r'\s'))) return null;

  return (query: query, start: at);
}

bool _isBoundary(int codeUnit) {
  final char = String.fromCharCode(codeUnit);
  return char.trim().isEmpty;
}

/// [candidates] worth offering for [query], best first.
///
/// Matches on display name and on the id's localpart, because people reach for
/// both — and a prefix match ranks above a contained one, so typing `al` puts
/// Alice above Michal.
List<MentionCandidate> rankMentions(
  List<MentionCandidate> candidates,
  String query, {
  int limit = 8,
}) {
  final needle = query.toLowerCase();

  final prefix = <MentionCandidate>[];
  final contains = <MentionCandidate>[];

  for (final candidate in candidates) {
    final name = candidate.displayName.toLowerCase();
    final localpart = _localpart(candidate.userId).toLowerCase();

    if (needle.isEmpty ||
        name.startsWith(needle) ||
        localpart.startsWith(needle)) {
      prefix.add(candidate);
    } else if (name.contains(needle) || localpart.contains(needle)) {
      contains.add(candidate);
    }
  }

  int byName(MentionCandidate a, MentionCandidate b) =>
      a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  prefix.sort(byName);
  contains.sort(byName);

  return [...prefix, ...contains].take(limit).toList();
}

/// Where [query] is in [name], or null when it is not in it.
///
/// Searched in the name as written, not in a lower-case copy: that can be
/// longer or shorter, and its positions would not fit.
({int start, int length})? mentionMatch(String name, String query) {
  if (query.isEmpty) return null;
  final match = RegExp(
    RegExp.escape(query),
    caseSensitive: false,
    unicode: true,
  ).firstMatch(name);
  if (match == null) return null;
  return (start: match.start, length: match.end - match.start);
}

String _localpart(String userId) {
  final colon = userId.indexOf(':');
  final start = userId.startsWith('@') ? 1 : 0;
  return colon < 0 ? userId.substring(start) : userId.substring(start, colon);
}

/// The text after accepting [candidate] for the run starting at [start].
///
/// A trailing space is added because the next thing typed is always the rest
/// of the sentence, and because without one the completion would immediately
/// re-open on the name it had just inserted.
({String text, int cursor}) applyMention({
  required String text,
  required int start,
  required int cursor,
  required MentionCandidate candidate,
}) {
  // The `@` is kept. It is what the user typed, it is what makes the plain
  // body read correctly on a client that ignores the HTML, and — the part that
  // actually matters — it is what `mentionedUserIds` and `splitMentions` match
  // on. Dropping it here would mean the message looked right in the composer
  // and then went out with no mention in it at all.
  final inserted = '@${candidate.displayName} ';
  final next = text.replaceRange(start, cursor, inserted);
  return (text: next, cursor: start + inserted.length);
}

/// The `m.mentions` content for a message that names [userIds].
///
/// Empty when nobody is named — and the key is then omitted entirely rather
/// than sent as an empty list, which is what the spec asks for and what stops
/// every ordinary message carrying a mention block that means nothing.
Map<String, Object?> mentionsBlock(Set<String> userIds) =>
    userIds.isEmpty ? const {} : {'user_ids': userIds.toList()..sort()};

/// The people named in [body], as far as [candidates] can identify them.
///
/// See [findMentions] for how a name is matched; this is the set that goes
/// into `m.mentions`, and so the set that gets a push.
///
/// Two members can share a display name, and the text alone cannot say which
/// one was meant, so a matched name mentions everyone who has it: pinging both
/// is better than silently missing the person the sender picked.
Set<String> mentionedUserIds(String body, List<MentionCandidate> candidates) {
  final names = {
    for (final m in findMentions(body, candidates)) m.candidate.displayName,
  };
  return {
    for (final c in candidates)
      if (names.contains(c.displayName)) c.userId,
  };
}

/// Whether the text before [cursor] ends in the beginning of a name of one of
/// [candidates], of however many words.
bool isTypingMention(
  String text,
  int cursor,
  List<MentionCandidate> candidates,
) {
  final before = text.substring(0, cursor).toLowerCase();
  final at = before.lastIndexOf('@');
  if (at < 0) return false;
  final typed = before.substring(at + 1);
  return candidates.any(
    (candidate) => candidate.displayName.toLowerCase().startsWith(typed),
  );
}

/// Every `@Name` in [body] that names one of [candidates], in body order.
///
/// Display names are matched longest-first and a match consumes its text:
/// "Alice Smith" and "Alice" can both be in a room, and matching the short one
/// as well would ping Alice for a message meant for Alice Smith — or, matched
/// first, leave "Smith" dangling outside the pill. A match must also end where
/// the name does, so `@Alice` does not ping a member called "Al".
///
/// Shared with `markdownToMatrixHtml`, so the pills a message shows and the
/// people it notifies cannot disagree.
List<({int start, int end, MentionCandidate candidate})> findMentions(
  String body,
  List<MentionCandidate> candidates,
) {
  final sorted = [
    for (final c in candidates)
      if (c.displayName.isNotEmpty) c,
  ]..sort((a, b) => b.displayName.length.compareTo(a.displayName.length));

  final claimed = List<bool>.filled(body.length, false);
  final found = <({int start, int end, MentionCandidate candidate})>[];

  for (final candidate in sorted) {
    final needle = '@${candidate.displayName}';
    var at = body.indexOf(needle);
    while (at >= 0) {
      final end = at + needle.length;
      // Claimed runs are at least as long as this one, so an overlap must
      // cover one of its ends.
      final free = !claimed[at] && !claimed[end - 1];
      if (free && !_continuesName(body, end, candidate.displayName)) {
        claimed.fillRange(at, end, true);
        found.add((start: at, end: end, candidate: candidate));
        at = body.indexOf(needle, end);
      } else {
        at = body.indexOf(needle, at + 1);
      }
    }
  }

  return found..sort((a, b) => a.start.compareTo(b.start));
}

/// Whether the text at [end] carries on the name that ends just before it,
/// so that the match there is only the start of a longer word.
///
/// A letter, digit or underscore continues a name — except in scripts that do
/// not put spaces between words, or attach particles straight to a name
/// (Chinese, Japanese, Korean, Thai and its neighbours): `@田中さん` and
/// `@철수가` still name 田中 and 철수, and `@Aliceは` names Alice.
bool _continuesName(String text, int end, String name) {
  if (end >= text.length) return false;
  if (_nameChar.matchAsPrefix(text, end) == null) return false;
  final lastOfName = String.fromCharCode(name.runes.last);
  return !_unspaced.hasMatch(lastOfName) &&
      _unspaced.matchAsPrefix(text, end) == null;
}

final _nameChar = RegExp(r'[\p{L}\p{N}\p{M}_]', unicode: true);

/// A character of a script written without spaces between words.
const unspacedScript =
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}'
    r'\p{Script=Hangul}\p{Script=Thai}\p{Script=Lao}\p{Script=Khmer}'
    r'\p{Script=Myanmar}]';

final _unspaced = RegExp(unspacedScript, unicode: true);
