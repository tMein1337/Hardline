// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/search/search_engine.dart';
import 'package:hardline/features/search/search_index.dart';
import 'package:hardline/features/search/search_query.dart';
import 'package:hardline/features/search/search_text.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

IndexedMessage msg(
  String id,
  String body, {
  String room = '!a:x',
  String sender = '@kai:x',
  int ts = 1000,
  IndexedKind kind = IndexedKind.text,
  bool link = false,
}) => IndexedMessage(
  eventId: '\$$id',
  roomId: room,
  senderId: sender,
  timestamp: ts,
  body: body,
  kind: kind,
  hasLink: link,
);

void main() {
  sqfliteFfiInit();
  late Database db;
  late SearchIndex index;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    index = await SearchIndex.open(db);
  });

  tearDown(() => db.close());

  Future<List<String>> ids(SearchQuery query, {Set<String>? rooms}) async => [
    for (final hit in await index.search(query, roomIds: rooms))
      hit.message.eventId,
  ];

  test('finds words by prefix, newest first, and marks them', () async {
    await index.add([
      msg('1', 'The overlay still comes up empty', ts: 1),
      msg('2', 'Overlays are fixed on main', ts: 2),
      msg('3', 'Nothing to see here', ts: 3),
    ]);
    expect(await ids(const SearchQuery(text: 'overlay')), [r'$2', r'$1']);
    final hits = await index.search(const SearchQuery(text: 'empty overlay'));
    expect(hits.single.message.eventId, r'$1');
    expect(splitHits(hits.single.snippet).where((p) => p.$2).map((p) => p.$1), [
      'overlay',
      'empty',
    ]);
  });

  test('ignores accents and treats typed syntax as words', () async {
    await index.add([
      msg('1', 'Hällo Wörld'),
      msg('2', 'a "quoted" AND -minus'),
    ]);
    expect(await ids(const SearchQuery(text: 'hallo')), [r'$1']);
    expect(await ids(const SearchQuery(text: 'AND')), [r'$2']);
    expect(await ids(const SearchQuery(text: '"quoted')), [r'$2']);
    expect(await ids(const SearchQuery(text: '-minus')), [r'$2']);
  });

  test('adding the same event twice keeps one row', () async {
    expect(await index.add([msg('1', 'one')]), 1);
    expect(await index.add([msg('1', 'one')]), 0);
    expect((await index.stats()).messages, 1);
  });

  test('says which events it holds, past the statement limit', () async {
    await index.add([for (var i = 0; i < 600; i += 2) msg('$i', 'm$i')]);
    final asked = [for (var i = 0; i < 600; i++) '\$$i'];
    final found = await index.existing(asked);
    expect(found, hasLength(300));
    expect(found, contains(r'$598'));
    expect(found, isNot(contains(r'$599')));
  });

  test('narrows by room, sender, kind, link and date', () async {
    await index.add([
      msg('1', 'photo of the build', kind: IndexedKind.image, ts: 10),
      msg('2', 'build log at https://x', link: true, ts: 20, room: '!b:x'),
      msg(
        '3',
        'build notes',
        sender: '@lena:x',
        kind: IndexedKind.file,
        ts: 30,
      ),
    ]);
    const build = SearchQuery(text: 'build');
    expect(await ids(build, rooms: {'!b:x'}), [r'$2']);
    expect(
      [
        for (final h in await index.search(build, senderIds: {'@lena:x'}))
          h.message.eventId,
      ],
      [r'$3'],
    );
    expect(await ids(build.withFilter(const HasFilter(SearchHas.image))), [
      r'$1',
    ]);
    expect(await ids(build.withFilter(const HasFilter(SearchHas.link))), [
      r'$2',
    ]);
    expect(await ids(build.withFilter(const HasFilter(SearchHas.file))), [
      r'$3',
    ]);
    // Filters alone search too.
    expect(
      await ids(const SearchQuery(filters: [HasFilter(SearchHas.image)])),
      [r'$1'],
    );
    expect(await ids(const SearchQuery()), isEmpty);
    expect(await index.search(build, roomIds: {}), isEmpty);
  });

  test('before: and after: use whole local days', () async {
    final dec1 = DateTime(2026, 12, 1, 12).millisecondsSinceEpoch;
    final dec2 = DateTime(2026, 12, 2, 12).millisecondsSinceEpoch;
    await index.add([msg('1', 'early', ts: dec1), msg('2', 'late', ts: dec2)]);
    final day = DateTime(2026, 12, 2);
    expect(
      await ids(SearchQuery(filters: [DateFilter(before: true, day: day)])),
      [r'$1'],
    );
    expect(
      await ids(
        SearchQuery(
          filters: [DateFilter(before: false, day: DateTime(2026, 12, 1))],
        ),
      ),
      [r'$2'],
    );
  });

  test('edits replace the text, redactions remove it', () async {
    await index.add([msg('1', 'tpyo here'), msg('2', 'secret')]);
    await index.replaceBody(
      r'$1',
      'typo here',
      sender: '@kai:x',
      timestamp: 2000,
    );
    expect(await ids(const SearchQuery(text: 'tpyo')), isEmpty);
    expect(await ids(const SearchQuery(text: 'typo')), [r'$1']);
    await index.remove(r'$2');
    expect(await ids(const SearchQuery(text: 'secret')), isEmpty);
  });

  test('only the newest edit by the author counts', () async {
    await index.add([msg('1', 'first')]);
    // Somebody else cannot rewrite the message.
    await index.replaceBody(r'$1', 'forged', sender: '@eve:x', timestamp: 5);
    expect(await ids(const SearchQuery(text: 'forged')), isEmpty);
    // Edits arriving newest first leave the newest text in place.
    await index.replaceBody(r'$1', 'third', sender: '@kai:x', timestamp: 30);
    await index.replaceBody(r'$1', 'second', sender: '@kai:x', timestamp: 20);
    expect(await ids(const SearchQuery(text: 'second')), isEmpty);
    expect(await ids(const SearchQuery(text: 'third')), [r'$1']);
  });

  test('an index from before ordered edits gains the column', () async {
    final old = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(old.close);
    await old.execute(
      'CREATE TABLE hardline_search_events ('
      'id INTEGER PRIMARY KEY, event_id TEXT NOT NULL UNIQUE, '
      'room_id TEXT NOT NULL, sender TEXT NOT NULL, ts INTEGER NOT NULL, '
      'kind TEXT NOT NULL, has_link INTEGER NOT NULL, body TEXT NOT NULL)',
    );
    final migrated = await SearchIndex.open(old);
    await migrated.add([msg('1', 'before')]);
    await migrated.replaceBody(r'$1', 'after', sender: '@kai:x', timestamp: 2);
    final hits = await migrated.search(const SearchQuery(text: 'after'));
    expect(hits.single.message.eventId, r'$1');
    // Opening again does not try to add it twice.
    await SearchIndex.open(old);
  });

  test('hit markers in a body are not taken for hits', () async {
    await index.add([msg('1', 'plain')]);
    await index.replaceBody(
      r'$1',
      'fake ${kHitStart}hit$kHitEnd here',
      sender: '@kai:x',
      timestamp: 2,
    );
    final hit = (await index.search(const SearchQuery(text: 'here'))).single;
    expect(splitHits(hit.snippet).where((p) => p.$2).map((p) => p.$1), [
      'here',
    ]);
    expect(
      splitHits(
        markWords('${kHitStart}fake$kHitEnd real', ['real']),
      ).where((p) => p.$2).map((p) => p.$1),
      ['real'],
    );
  });

  test('removeRoom forgets only that room', () async {
    await index.add([msg('1', 'a'), msg('2', 'b', room: '!b:x')]);
    await index.removeRoom('!a:x');
    expect(await index.stats(), (messages: 1, rooms: 1));
  });

  test('around gives the neighbours in the same room, oldest first', () async {
    await index.add([
      for (var i = 1; i <= 6; i++) msg('$i', 'line $i', ts: i * 10),
      msg('x', 'elsewhere', ts: 35, room: '!b:x'),
    ]);
    final hit = (await index.search(
      const SearchQuery(text: 'line'),
    )).firstWhere((h) => h.message.eventId == r'$3');
    final lines = await index.around(hit.message, before: 2, after: 2);
    expect(lines.map((m) => m.eventId), [r'$1', r'$2', r'$3', r'$4', r'$5']);
  });

  test('stats and clear', () async {
    await index.add([msg('1', 'a'), msg('2', 'b', room: '!b:x')]);
    expect(await index.stats(), (messages: 2, rooms: 2));
    await index.clear();
    expect(await index.stats(), (messages: 0, rooms: 0));
    expect(await ids(const SearchQuery(text: 'a')), isEmpty);
    // Still usable afterwards.
    await index.add([msg('3', 'again')]);
    expect(await ids(const SearchQuery(text: 'again')), [r'$3']);
  });

  group('results', () {
    test('markWords marks words that start like the query', () {
      final marked = markWords('Overlay overlays Moverlay', ['overlay']);
      expect(splitHits(marked).where((p) => p.$2).map((p) => p.$1), [
        'Overlay',
        'overlays',
      ]);
    });

    test('mergeMessages keeps each event once, newest first', () {
      MessageResult r(String id, int ts, {bool server = false}) =>
          MessageResult(
            message: msg(id, 'x', ts: ts),
            snippet: 'x',
            senderName: 'Kai',
            roomName: 'room',
            isDirect: false,
            fromServer: server,
          );
      final merged = mergeMessages(
        [r('1', 10), r('2', 30)],
        [r('2', 30, server: true), r('3', 20, server: true)],
      );
      expect(merged.map((m) => m.message.eventId), [r'$2', r'$3', r'$1']);
      expect(merged.first.fromServer, isFalse);
    });

    test('splitHits copes with a missing end marker', () {
      expect(splitHits('a${kHitStart}b'), [('a', false), ('b', true)]);
      expect(splitHits('plain'), [('plain', false)]);
    });
  });
}
