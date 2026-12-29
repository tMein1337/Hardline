// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../chat/attachments/attachment_kind.dart';
import '../chat/voice_messages/voice_message_content.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'search_query.dart';

/// Marks the start of a hit inside a snippet. Private-use characters, so
/// nothing anybody types can be mistaken for one.
const kHitStart = '';

/// Marks the end of a hit inside a snippet.
const kHitEnd = '';

/// [text] without [kHitStart] and [kHitEnd]. Nobody types them, but a sender
/// can put them in a message on purpose, and then words would light up as
/// hits that are none, or a real hit would be cut short.
String stripHitMarkers(String text) =>
    text.replaceAll(kHitStart, '').replaceAll(kHitEnd, '');

/// What kind of message a row is, for `has:`.
enum IndexedKind { text, image, video, file }

/// One message as the index keeps it.
@immutable
class IndexedMessage {
  const IndexedMessage({
    required this.eventId,
    required this.roomId,
    required this.senderId,
    required this.timestamp,
    required this.body,
    this.kind = IndexedKind.text,
    this.hasLink = false,
  });

  final String eventId;
  final String roomId;
  final String senderId;

  /// Milliseconds since the epoch, from the server.
  final int timestamp;
  final String body;
  final IndexedKind kind;
  final bool hasLink;

  static final _link = RegExp(r'https?://\S', caseSensitive: false);

  /// The row for [event], or null for anything that is not a readable message:
  /// state, reactions, edits, still-encrypted events, redacted ones.
  static IndexedMessage? fromEvent(Event event) {
    if (event.type != EventTypes.Message) return null;
    if (event.redacted) return null;
    if (event.relationshipType == RelationshipTypes.edit) return null;
    final eventId = event.eventId;
    if (eventId.isEmpty || !eventId.startsWith(r'$')) return null;
    final raw = indexedBody(event.content);
    if (raw == null) return null;
    final body = stripHitMarkers(raw);
    if (body.trim().isEmpty) return null;
    return IndexedMessage(
      eventId: eventId,
      roomId: event.roomId!,
      senderId: event.senderId,
      timestamp: event.originServerTs.millisecondsSinceEpoch,
      body: body,
      kind: switch (event.messageType) {
        MessageTypes.Image => IndexedKind.image,
        MessageTypes.Video => IndexedKind.video,
        MessageTypes.File || MessageTypes.Audio => IndexedKind.file,
        _ => IndexedKind.text,
      },
      hasLink: _link.hasMatch(body),
    );
  }

  factory IndexedMessage._fromRow(Map<String, Object?> row) => IndexedMessage(
    eventId: row['event_id']! as String,
    roomId: row['room_id']! as String,
    senderId: row['sender']! as String,
    timestamp: row['ts']! as int,
    body: row['body']! as String,
    kind: IndexedKind.values.byName(row['kind']! as String),
    hasLink: row['has_link'] == 1,
  );
}

/// The text to find a message with [content] by: its body, and for an
/// attachment with a caption the file name too. A file is listed by its first
/// line, which is the name; for a picture the caption says more.
String? indexedBody(Map<String, Object?> content) {
  final caption = attachmentCaption(content);
  final name = content.tryGet<String>('filename');
  if (caption == null || name == null || isVoiceMessageContent(content)) {
    return content.tryGet<String>('body');
  }
  return switch (content['msgtype']) {
    MessageTypes.Image || MessageTypes.Video => '$caption\n$name',
    MessageTypes.File || MessageTypes.Audio => '$name\n$caption',
    _ => content.tryGet<String>('body'),
  };
}

/// A message the index found, with the matching words marked.
@immutable
class IndexHit {
  const IndexHit({required this.message, required this.snippet});

  final IndexedMessage message;

  /// The body around the hit, with each match between [kHitStart] and
  /// [kHitEnd].
  final String snippet;
}

/// Full-text search over messages, kept on this computer.
///
/// Lives in the account's own database, the same file the SDK uses, so the
/// `PRAGMA key` that encrypts the store encrypts the index too, page by page.
/// There is no second file to protect and nothing to keep in step: when the
/// store is locked, so is every word in here.
///
/// Two tables. `hardline_search_events` holds the rows and gives each event id
/// a stable rowid; `hardline_search` is an FTS5 index over their bodies with
/// that table as its external content, kept current by triggers.
class SearchIndex {
  SearchIndex(this._db);

  final Database _db;

  static const _rows = 'hardline_search_events';
  static const _fts = 'hardline_search';

  /// Creates the tables if they are not there yet.
  static Future<SearchIndex> open(Database db) async {
    final index = SearchIndex(db);
    await index._create();
    return index;
  }

  Future<void> _create() async {
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS $_rows ('
      'id INTEGER PRIMARY KEY, '
      'event_id TEXT NOT NULL UNIQUE, '
      'room_id TEXT NOT NULL, '
      'sender TEXT NOT NULL, '
      'ts INTEGER NOT NULL, '
      'kind TEXT NOT NULL, '
      'has_link INTEGER NOT NULL, '
      'body TEXT NOT NULL, '
      'edited_ts INTEGER)',
    );
    // Indexes made before edits were ordered lack the column. A row's
    // edited_ts is the time of the edit whose text it holds, null for the
    // original.
    final columns = await _db.rawQuery('PRAGMA table_info($_rows)');
    if (!columns.any((c) => c['name'] == 'edited_ts')) {
      await _db.execute('ALTER TABLE $_rows ADD COLUMN edited_ts INTEGER');
    }
    await _db.execute(
      'CREATE INDEX IF NOT EXISTS ${_rows}_room_ts ON $_rows (room_id, ts)',
    );
    await _db.execute('CREATE INDEX IF NOT EXISTS ${_rows}_ts ON $_rows (ts)');
    // remove_diacritics: "hallo" finds "Hällo", which is what anyone typing
    // on a keyboard without umlauts expects.
    await _db.execute(
      'CREATE VIRTUAL TABLE IF NOT EXISTS $_fts USING fts5('
      "body, content='$_rows', content_rowid='id', "
      "tokenize='unicode61 remove_diacritics 2')",
    );
    await _db.execute(
      'CREATE TRIGGER IF NOT EXISTS ${_rows}_ai AFTER INSERT ON $_rows BEGIN '
      'INSERT INTO $_fts(rowid, body) VALUES (new.id, new.body); END',
    );
    await _db.execute(
      'CREATE TRIGGER IF NOT EXISTS ${_rows}_ad AFTER DELETE ON $_rows BEGIN '
      "INSERT INTO $_fts($_fts, rowid, body) VALUES ('delete', old.id, old.body); "
      'END',
    );
    await _db.execute(
      'CREATE TRIGGER IF NOT EXISTS ${_rows}_au AFTER UPDATE OF body ON $_rows '
      'BEGIN '
      "INSERT INTO $_fts($_fts, rowid, body) VALUES ('delete', old.id, old.body); "
      'INSERT INTO $_fts(rowid, body) VALUES (new.id, new.body); END',
    );
  }

  /// Adds [messages]; ones already in the index are left as they are.
  Future<int> add(Iterable<IndexedMessage> messages) async {
    final list = messages.toList();
    if (list.isEmpty) return 0;
    var added = 0;
    await _db.transaction((txn) async {
      for (final m in list) {
        final id = await txn.rawInsert(
          'INSERT OR IGNORE INTO $_rows '
          '(event_id, room_id, sender, ts, kind, has_link, body) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          [
            m.eventId,
            m.roomId,
            m.senderId,
            m.timestamp,
            m.kind.name,
            m.hasLink ? 1 : 0,
            m.body,
          ],
        );
        if (id > 0) added++;
      }
    });
    return added;
  }

  /// When the newest message of [roomId] in the index was sent, in
  /// milliseconds since the epoch, of those sent before [below] if given;
  /// null for a room with none.
  Future<int?> newest(String roomId, {int? below}) async {
    final rows = await _db.rawQuery(
      'SELECT max(ts) AS ts FROM $_rows WHERE room_id = ?'
      '${below == null ? '' : ' AND ts < ?'}',
      [roomId, ?below],
    );
    return rows.first['ts'] as int?;
  }

  /// Which of [eventIds] are in the index.
  Future<Set<String>> existing(Iterable<String> eventIds) async {
    final ids = eventIds.toSet().toList();
    final found = <String>{};
    // SQLite caps the number of `?` in one statement.
    for (var i = 0; i < ids.length; i += 500) {
      final part = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
      final rows = await _db.query(
        _rows,
        columns: ['event_id'],
        where: 'event_id IN (${List.filled(part.length, '?').join(', ')})',
        whereArgs: part,
      );
      for (final row in rows) {
        found.add(row['event_id']! as String);
      }
    }
    return found;
  }

  /// Replaces the text of [eventId] with that of an edit [sender] sent at
  /// [timestamp].
  ///
  /// Only the author may edit a message, as the spec says, so an edit from
  /// anybody else is ignored. Edits arrive in any order (history loads
  /// backwards), so an edit older than the one already applied is ignored
  /// too.
  Future<void> replaceBody(
    String eventId,
    String body, {
    required String sender,
    required int timestamp,
  }) {
    final clean = stripHitMarkers(body);
    return _db.update(
      _rows,
      {
        'body': clean,
        'has_link': IndexedMessage._link.hasMatch(clean) ? 1 : 0,
        'edited_ts': timestamp,
      },
      where:
          'event_id = ? AND sender = ? AND (edited_ts IS NULL OR edited_ts < ?)',
      whereArgs: [eventId, sender, timestamp],
    );
  }

  /// Forgets [eventId], for a redaction.
  Future<void> remove(String eventId) =>
      _db.delete(_rows, where: 'event_id = ?', whereArgs: [eventId]);

  /// Forgets every message of [roomId], for a room that was left.
  Future<void> removeRoom(String roomId) =>
      _db.delete(_rows, where: 'room_id = ?', whereArgs: [roomId]);

  /// Empties the index. The space is given back to the file's free list.
  Future<void> clear() async {
    await _db.delete(_rows);
    await _db.execute("INSERT INTO $_fts($_fts) VALUES ('rebuild')");
  }

  /// How many messages, in how many rooms.
  Future<({int messages, int rooms})> stats() async {
    final rows = await _db.rawQuery(
      'SELECT count(*) AS n, count(DISTINCT room_id) AS r FROM $_rows',
    );
    final row = rows.first;
    return (messages: row['n']! as int, rooms: row['r']! as int);
  }

  /// Messages matching [query], newest first.
  ///
  /// [roomIds] and [senderIds] narrow it down; null means any. The query's
  /// own `from:` and `in:` filters are names and are resolved by the caller
  /// into these two sets, since only the caller knows who is called what.
  Future<List<IndexHit>> search(
    SearchQuery query, {
    Set<String>? roomIds,
    Set<String>? senderIds,
    Set<IndexedKind>? kinds,
    int limit = 50,
  }) async {
    if (roomIds != null && roomIds.isEmpty) return const [];
    if (senderIds != null && senderIds.isEmpty) return const [];

    final where = <String>[];
    final args = <Object?>[];
    final match = ftsExpression(query.words);
    if (match != null) {
      where.add('$_fts MATCH ?');
      args.add(match);
    }
    if (roomIds != null) {
      where.add('r.room_id IN (${List.filled(roomIds.length, '?').join(',')})');
      args.addAll(roomIds);
    }
    if (senderIds != null) {
      where.add(
        'r.sender IN (${List.filled(senderIds.length, '?').join(',')})',
      );
      args.addAll(senderIds);
    }
    if (kinds != null) {
      if (kinds.isEmpty) return const [];
      where.add('r.kind IN (${kinds.map((k) => "'${k.name}'").join(',')})');
    }
    if (query.filter<HasFilter>()?.has case final has?) {
      where.add(switch (has) {
        SearchHas.link => 'r.has_link = 1',
        _ => "r.kind = '${_kindOf(has).name}'",
      });
    }
    for (final date in query.filters.whereType<DateFilter>()) {
      where.add(date.before ? 'r.ts < ?' : 'r.ts >= ?');
      args.add(date.bound);
    }
    if (where.isEmpty) return const [];

    final columns =
        'r.event_id, r.room_id, r.sender, r.ts, r.kind, r.has_link, r.body';
    final sql = match == null
        ? 'SELECT $columns, r.body AS snip FROM $_rows r '
              'WHERE ${where.join(' AND ')} ORDER BY r.ts DESC LIMIT ?'
        : 'SELECT $columns, '
              "snippet($_fts, 0, '$kHitStart', '$kHitEnd', '…', 16) AS snip "
              'FROM $_fts JOIN $_rows r ON r.id = $_fts.rowid '
              'WHERE ${where.join(' AND ')} ORDER BY r.ts DESC LIMIT ?';
    args.add(limit);

    final rows = await _db.rawQuery(sql, args);
    return [
      for (final row in rows)
        IndexHit(
          message: IndexedMessage._fromRow(row),
          snippet: row['snip']! as String,
        ),
    ];
  }

  /// [message] with up to [before] messages before it and [after] after it in
  /// the same room, oldest first.
  Future<List<IndexedMessage>> around(
    IndexedMessage message, {
    int before = 2,
    int after = 2,
  }) async {
    final older = await _db.rawQuery(
      'SELECT * FROM $_rows WHERE room_id = ? AND ts <= ? AND event_id != ? '
      'ORDER BY ts DESC LIMIT ?',
      [message.roomId, message.timestamp, message.eventId, before],
    );
    final newer = await _db.rawQuery(
      'SELECT * FROM $_rows WHERE room_id = ? AND ts >= ? AND event_id != ? '
      'ORDER BY ts ASC LIMIT ?',
      [message.roomId, message.timestamp, message.eventId, after],
    );
    return [
      ...older.reversed.map(IndexedMessage._fromRow),
      message,
      ...newer.map(IndexedMessage._fromRow),
    ];
  }

  static IndexedKind _kindOf(SearchHas has) => switch (has) {
    SearchHas.image => IndexedKind.image,
    SearchHas.video => IndexedKind.video,
    SearchHas.file => IndexedKind.file,
    SearchHas.link => IndexedKind.text,
  };
}
