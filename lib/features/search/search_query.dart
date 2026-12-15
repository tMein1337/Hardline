// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import '../../l10n/l10n.dart';

/// Where a search looks.
enum SearchScope {
  everywhere,
  room,
  rooms,
  dms;

  String get label => switch (this) {
    SearchScope.everywhere => l10n.everywhere,
    SearchScope.room => l10n.room2,
    SearchScope.rooms => l10n.rooms,
    SearchScope.dms => l10n.directMessagesShort,
  };
}

/// What a `has:` filter asks for.
enum SearchHas {
  image,
  video,
  file,
  link;

  const SearchHas();

  String get label => switch (this) {
    SearchHas.image => l10n.images,
    SearchHas.video => l10n.videos,
    SearchHas.file => l10n.files,
    SearchHas.link => l10n.links,
  };

  static SearchHas? parse(String word) => switch (word.toLowerCase()) {
    'image' || 'images' || 'photo' || 'photos' => SearchHas.image,
    'video' || 'videos' => SearchHas.video,
    'file' || 'files' => SearchHas.file,
    'link' || 'links' => SearchHas.link,
    _ => null,
  };
}

/// One filter chip in the search field.
@immutable
sealed class QueryFilter {
  const QueryFilter();

  /// As typed: `from:`, `has:`, `before:`, `after:`, `in:`.
  String get key;

  /// What the chip shows after the key.
  String get value;
}

class FromFilter extends QueryFilter {
  const FromFilter(this.who);

  /// A user id, or part of a name.
  final String who;

  @override
  String get key => 'from:';

  @override
  String get value => who;

  @override
  bool operator ==(Object other) => other is FromFilter && other.who == who;

  @override
  int get hashCode => Object.hash('from', who);
}

class HasFilter extends QueryFilter {
  const HasFilter(this.has);

  final SearchHas has;

  @override
  String get key => 'has:';

  @override
  String get value => has.name;

  @override
  bool operator ==(Object other) => other is HasFilter && other.has == has;

  @override
  int get hashCode => Object.hash('has', has);
}

class DateFilter extends QueryFilter {
  const DateFilter({required this.before, required this.day});

  /// `before:` when true, `after:` otherwise.
  final bool before;

  /// Midnight, local time.
  final DateTime day;

  @override
  String get key => before ? 'before:' : 'after:';

  @override
  String get value => '${day.year}-${_two(day.month)}-${_two(day.day)}';

  /// The bound in milliseconds: before the day starts, or after it ends.
  int get bound => before
      ? day.millisecondsSinceEpoch
      : DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch;

  @override
  bool operator ==(Object other) =>
      other is DateFilter && other.before == before && other.day == day;

  @override
  int get hashCode => Object.hash('date', before, day);
}

class InFilter extends QueryFilter {
  const InFilter(this.room);

  /// Part of a room name.
  final String room;

  @override
  String get key => 'in:';

  @override
  String get value => room;

  @override
  bool operator ==(Object other) => other is InFilter && other.room == room;

  @override
  int get hashCode => Object.hash('in', room);
}

String _two(int n) => n.toString().padLeft(2, '0');

/// The search field, read: the words to look for and the filters.
@immutable
class SearchQuery {
  const SearchQuery({this.text = '', this.filters = const []});

  /// The words, without any filter.
  final String text;
  final List<QueryFilter> filters;

  bool get isEmpty => text.trim().isEmpty && filters.isEmpty;

  /// The words, split.
  List<String> get words =>
      text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

  T? filter<T extends QueryFilter>() => filters.whereType<T>().firstOrNull;

  /// Adds [filter], replacing one of the same key.
  SearchQuery withFilter(QueryFilter filter) => SearchQuery(
    text: text,
    filters: [
      for (final f in filters)
        if (f.key != filter.key) f,
      filter,
    ],
  );

  SearchQuery without(QueryFilter filter) => SearchQuery(
    text: text,
    filters: [
      for (final f in filters)
        if (f != filter) f,
    ],
  );

  SearchQuery withText(String text) =>
      SearchQuery(text: text, filters: filters);

  /// Reads typed filters out of [input]: `from:@kai:example.org has:image`.
  ///
  /// A filter is only taken once it is followed by a space, so the chip does
  /// not appear while the value is still being typed. [complete] takes the last
  /// one too, for Enter.
  static SearchQuery parse(
    String input, {
    List<QueryFilter> filters = const [],
    bool complete = false,
  }) {
    var query = SearchQuery(filters: filters);
    final words = <String>[];
    final parts = input.split(' ');
    for (final (index, part) in parts.indexed) {
      final last = index == parts.length - 1;
      final filter = (last && !complete) ? null : parseFilter(part);
      if (filter != null) {
        query = query.withFilter(filter);
      } else {
        words.add(part);
      }
    }
    return query.withText(words.join(' '));
  }

  /// One `key:value` word as a filter, or null.
  static QueryFilter? parseFilter(String word) {
    final colon = word.indexOf(':');
    if (colon <= 0 || colon == word.length - 1) return null;
    final key = word.substring(0, colon).toLowerCase();
    final value = word.substring(colon + 1);
    return switch (key) {
      'from' => FromFilter(value),
      'has' => switch (SearchHas.parse(value)) {
        final has? => HasFilter(has),
        null => null,
      },
      'before' || 'after' => switch (parseDay(value)) {
        final day? => DateFilter(before: key == 'before', day: day),
        null => null,
      },
      'in' => InFilter(value),
      _ => null,
    };
  }

  /// `2026-12-01`, `2026-12`, or `12/01/2026`.
  static DateTime? parseDay(String text) {
    final iso = RegExp(r'^(\d{4})-(\d{1,2})(?:-(\d{1,2}))?$').firstMatch(text);
    if (iso != null) {
      final year = int.parse(iso[1]!);
      final month = int.parse(iso[2]!);
      final day = iso[3] == null ? 1 : int.parse(iso[3]!);
      if (month < 1 || month > 12 || day < 1 || day > 31) return null;
      return DateTime(year, month, day);
    }
    final us = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(text);
    if (us != null) {
      final month = int.parse(us[1]!);
      final day = int.parse(us[2]!);
      if (month < 1 || month > 12 || day < 1 || day > 31) return null;
      return DateTime(int.parse(us[3]!), month, day);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is SearchQuery &&
      other.text == text &&
      listEquals(other.filters, filters);

  @override
  int get hashCode => Object.hash(text, Object.hashAll(filters));
}

/// The FTS5 expression for [words]: every word must appear, each as a prefix.
///
/// Every word is quoted, so nothing typed is read as FTS syntax (`AND`, `-`,
/// `*`, a stray quote). Null when there is nothing to match.
String? ftsExpression(List<String> words) {
  final terms = [
    for (final word in words)
      if (word.replaceAll('"', '').trim() case final w when w.isNotEmpty)
        '"$w"*',
  ];
  return terms.isEmpty ? null : terms.join(' ');
}
