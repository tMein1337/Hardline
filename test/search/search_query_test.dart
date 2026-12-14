// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/search/search_query.dart';

void main() {
  test('takes finished filters out of the text', () {
    final q = SearchQuery.parse('overlay from:@kai:x has:images  crash');
    expect(q.text, 'overlay  crash');
    expect(q.words, ['overlay', 'crash']);
    expect(q.filters, [
      const FromFilter('@kai:x'),
      const HasFilter(SearchHas.image),
    ]);
  });

  test('leaves a filter that is still being typed, until Enter', () {
    final typing = SearchQuery.parse('overlay has:ima');
    expect(typing.filters, isEmpty);
    expect(typing.text, 'overlay has:ima');
    final done = SearchQuery.parse('overlay has:image', complete: true);
    expect(done.filters, [const HasFilter(SearchHas.image)]);
    expect(done.text, 'overlay');
  });

  test('unknown keys and values stay words', () {
    final q = SearchQuery.parse(
      'http://x has:nothing before:soon to:me ',
      complete: true,
    );
    expect(q.filters, isEmpty);
    expect(q.words, ['http://x', 'has:nothing', 'before:soon', 'to:me']);
  });

  test('a second filter of the same key replaces the first', () {
    final q = SearchQuery.parse('has:image has:file ');
    expect(q.filters, [const HasFilter(SearchHas.file)]);
    expect(q.without(const HasFilter(SearchHas.file)).filters, isEmpty);
  });

  test('dates', () {
    expect(SearchQuery.parseDay('2026-12-01'), DateTime(2026, 12, 1));
    expect(SearchQuery.parseDay('2026-12'), DateTime(2026, 12, 1));
    expect(SearchQuery.parseDay('12/24/2026'), DateTime(2026, 12, 24));
    expect(SearchQuery.parseDay('2026-13-01'), isNull);
    expect(SearchQuery.parseDay('yesterday'), isNull);
    final before = DateFilter(before: true, day: DateTime(2026, 12, 2));
    final after = DateFilter(before: false, day: DateTime(2026, 12, 2));
    expect(before.value, '2026-12-02');
    expect(before.bound, DateTime(2026, 12, 2).millisecondsSinceEpoch);
    expect(after.bound, DateTime(2026, 12, 3).millisecondsSinceEpoch);
  });

  test('the FTS expression quotes every word', () {
    expect(ftsExpression(['over', 'AND', '"x']), '"over"* "AND"* "x"*');
    expect(ftsExpression(['""']), isNull);
    expect(ftsExpression([]), isNull);
  });
}
