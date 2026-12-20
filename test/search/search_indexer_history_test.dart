// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/storage/hardline_store.dart';
import 'package:hardline/core/storage/store_cipher.dart';
import 'package:hardline/features/search/search_index.dart';
import 'package:hardline/features/search/search_indexer.dart';
import 'package:hardline/features/search/search_query.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _room = '!room:example.org';

void main() {
  sqfliteFfiInit();

  late Directory dir;
  late HardlineStore store;
  late Client client;
  late List<String?> requestedFrom;

  // The server's history, oldest page last: a photo, then the room's start.
  late Map<String, Map<String, Object?>> pages;
  Map<String, Map<String, Object?>> serverHistory() => {
    't1': {
      'start': 't1',
      'end': 't2',
      'chunk': [
        {
          'type': 'm.room.message',
          'event_id': r'$photo',
          'room_id': _room,
          'sender': '@kai:example.org',
          'origin_server_ts': 1000,
          'content': {
            'msgtype': 'm.image',
            'body': 'beach.jpg',
            'url': 'mxc://example.org/beach',
          },
        },
      ],
    },
    // The oldest page: some servers leave out `end` instead of sending an
    // empty page after it.
    't2': {
      'start': 't2',
      'chunk': [
        {
          'type': 'm.room.message',
          'event_id': r'$first',
          'room_id': _room,
          'sender': '@kai:example.org',
          'origin_server_ts': 10,
          'content': {
            'msgtype': 'm.image',
            'body': 'first.jpg',
            'url': 'mxc://example.org/first',
          },
        },
      ],
    },
  };

  setUp(() async {
    pages = serverHistory();
    dir = Directory.systemTemp.createTempSync('hardline_indexer');
    store = await HardlineStore.init(
      name: 'test_client',
      connection: await openStore(
        path: '${dir.path}/store.sqlite',
        passphrase: null,
      ),
      maxFileSize: 10 * 1024 * 1024,
      factory: databaseFactoryFfi,
    );
    requestedFrom = [];
    client = Client(
      'test_client',
      database: store,
      httpClient: MockClient((request) async {
        if (!request.url.path.endsWith('/messages')) {
          return http.Response('{}', 404);
        }
        final from = request.url.queryParameters['from'];
        requestedFrom.add(from);
        return http.Response(
          jsonEncode(pages[from]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    client.homeserver = Uri.parse('https://example.org');
    client.accessToken = 'token';
    client.rooms.add(
      Room(
        id: _room,
        client: client,
        membership: Membership.join,
        prev_batch: 't1',
      ),
    );
  });

  tearDown(() async {
    await store.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {
      // See store_cipher_test.dart.
    }
  });

  Future<ProviderContainer> start({bool enabled = true}) async {
    SharedPreferences.setMockInitialValues({'search_index_v1': enabled});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(container.dispose);
    container.listen(searchIndexerProvider, (_, _) {});
    await container.read(searchIndexProvider.future);
    // Let the start-up pass run.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return container;
  }

  Future<List<String>> photos(ProviderContainer container) async {
    final index = (await container.read(searchIndexProvider.future))!;
    final hits = await index.search(
      SearchQuery.parse('', complete: true),
      roomIds: {_room},
      kinds: {IndexedKind.image, IndexedKind.video},
    );
    return [for (final h in hits) h.message.eventId];
  }

  test('older history from the server ends up in the index', () async {
    final container = await start();
    final load = container.read(loadOlderMediaProvider);
    expect(await photos(container), isEmpty);

    expect(await load(_room), isTrue);
    expect(await photos(container), [r'$photo']);
    // Kept for the media tab's tiles.
    expect(
      container
          .read(searchIndexerProvider.notifier)
          .historyEvent(_room, r'$photo')
          ?.body,
      'beach.jpg',
    );

    // The next page has no `end`: the start of the room, still indexed.
    expect(await load(_room), isFalse);
    expect(await photos(container), [r'$photo', r'$first']);
    expect(requestedFrom, ['t1', 't2']);

    // Nothing older to ask for.
    expect(await load(_room), isFalse);
    expect(requestedFrom, ['t1', 't2']);
  });

  test('the history is not handed to an open chat timeline', () async {
    final container = await start();
    final history = <String>[];
    final sub = client.onHistoryEvent.stream.listen(
      (e) => history.add(e.eventId),
    );
    addTearDown(sub.cancel);
    await container.read(loadOlderMediaProvider)(_room);
    await Future<void>.delayed(Duration.zero);
    expect(await photos(container), [r'$photo']);
    expect(history, isEmpty);
  });

  test('a second caller shares the page being loaded', () async {
    final container = await start();
    final load = container.read(loadOlderMediaProvider);
    final both = await Future.wait([load(_room), load(_room)]);
    expect(both, [true, true]);
    expect(requestedFrom, ['t1']);
  });

  test('an edit a page before its message still lands', () async {
    pages['t1'] = {
      'start': 't1',
      'end': 't2',
      'chunk': [
        {
          'type': 'm.room.message',
          'event_id': r'$edit',
          'room_id': _room,
          'sender': '@kai:example.org',
          'origin_server_ts': 2000,
          'content': {
            'msgtype': 'm.text',
            'body': '* sunset.jpg',
            'm.new_content': {'msgtype': 'm.image', 'body': 'sunset.jpg'},
            'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$first'},
          },
        },
      ],
    };
    final container = await start();
    final load = container.read(loadOlderMediaProvider);
    await load(_room);
    await load(_room);
    final index = (await container.read(searchIndexProvider.future))!;
    final hits = await index.search(
      SearchQuery.parse('sunset', complete: true),
      roomIds: {_room},
    );
    expect([for (final h in hits) h.message.eventId], [r'$first']);
  });

  test('an empty page with an `end` is not the start of the room', () async {
    pages['t1'] = {'start': 't1', 'end': 't2', 'chunk': <Object>[]};
    final container = await start();
    final load = container.read(loadOlderMediaProvider);
    expect(await load(_room), isTrue);
    expect(await load(_room), isFalse);
    expect(await photos(container), [r'$first']);
  });

  test('clearing the index starts the history over', () async {
    final container = await start();
    final load = container.read(loadOlderMediaProvider);
    await load(_room);
    await load(_room);
    final before = container.read(searchIndexerProvider).historyResets;

    await container.read(searchIndexerProvider.notifier).clear();
    expect(
      container.read(searchIndexerProvider).historyResets,
      greaterThan(before),
    );
    expect(await load(_room), isTrue);
    expect(await photos(container), [r'$photo']);
    expect(requestedFrom, ['t1', 't2', 't1']);
  });

  test('an edit in the store finds its message in server history', () async {
    final room = client.getRoomById(_room)!;
    await store.storeEventUpdate(
      _room,
      Event(
        type: EventTypes.Message,
        eventId: r'$fix',
        senderId: '@kai:example.org',
        originServerTs: DateTime.fromMillisecondsSinceEpoch(5000),
        room: room,
        content: {
          'msgtype': 'm.text',
          'body': '* lagoon.jpg',
          'm.new_content': {'msgtype': 'm.image', 'body': 'lagoon.jpg'},
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$photo'},
        },
      ),
      EventUpdateType.timeline,
      client,
    );
    final container = await start();
    await container.read(loadOlderMediaProvider)(_room);
    final index = (await container.read(searchIndexProvider.future))!;
    final hits = await index.search(
      SearchQuery.parse('lagoon', complete: true),
      roomIds: {_room},
    );
    expect([for (final h in hits) h.message.eventId], [r'$photo']);
  });

  test('a gap is filled in, without starting the room over', () async {
    pages['g1'] = {
      'start': 'g1',
      'end': 'g2',
      'chunk': [
        {
          'type': 'm.room.message',
          'event_id': r'$gap',
          'room_id': _room,
          'sender': '@kai:example.org',
          'origin_server_ts': 3000,
          'content': {
            'msgtype': 'm.image',
            'body': 'gap.jpg',
            'url': 'mxc://example.org/gap',
          },
        },
        // Already indexed: the gap is closed here.
        (pages['t1']!['chunk']! as List).first,
      ],
    };
    final container = await start();
    final load = container.read(loadOlderMediaProvider);
    await load(_room);
    expect(await load(_room), isFalse);
    final notifier = container.read(searchIndexerProvider.notifier);
    final epoch = notifier.historyEpoch(_room);

    client.onSync.add(
      SyncUpdate(
        nextBatch: 'n',
        rooms: RoomsUpdate(
          join: {
            _room: JoinedRoomUpdate(
              timeline: TimelineUpdate(limited: true, prevBatch: 'g1'),
            ),
          },
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(notifier.historyEpoch(_room), isNot(epoch));

    expect(await load(_room), isTrue);
    expect(await photos(container), [r'$gap', r'$photo', r'$first']);
    // Closed, and the room's start was reached before.
    expect(await load(_room), isFalse);
    expect(requestedFrom, ['t1', 't2', 'g1']);
  });

  test('a store of more than one part is read to its end', () async {
    final room = client.getRoomById(_room)!;
    Event stored(String id, int ts, Map<String, Object?> content) => Event(
      type: EventTypes.Message,
      eventId: id,
      senderId: '@kai:example.org',
      originServerTs: DateTime.fromMillisecondsSinceEpoch(ts),
      room: room,
      content: content,
    );
    // Oldest first, as the sync stores them.
    await store.storeEventUpdate(
      _room,
      stored(r'$stored', 100, {
        'msgtype': 'm.image',
        'body': 'stored.jpg',
        'url': 'mxc://example.org/stored',
      }),
      EventUpdateType.timeline,
      client,
    );
    for (var i = 0; i < SearchIndexer.storePage + 100; i++) {
      await store.storeEventUpdate(
        _room,
        stored('\$t$i', 200 + i, {'msgtype': 'm.text', 'body': 'hi $i'}),
        EventUpdateType.timeline,
        client,
      );
    }
    final container = await start();
    expect(await container.read(loadOlderMediaProvider)(_room), isTrue);
    expect(await photos(container), [r'$photo', r'$stored']);
    expect(requestedFrom, ['t1']);
  });

  test('a gap the chat already began is still filled to its end', () async {
    Map<String, Object?> image(String id, int ts) => {
      'type': 'm.room.message',
      'event_id': id,
      'room_id': _room,
      'sender': '@kai:example.org',
      'origin_server_ts': ts,
      'content': {'msgtype': 'm.image', 'body': '$id.jpg', 'url': 'mxc://x/y'},
    };
    pages['g1'] = {
      'start': 'g1',
      'end': 'g2',
      'chunk': [image(r'$new', 5000)],
    };
    pages['g2'] = {
      'start': 'g2',
      'end': 'g3',
      'chunk': [image(r'$mid', 4000), (pages['t1']!['chunk']! as List).first],
    };
    final container = await start();
    final load = container.read(loadOlderMediaProvider);
    await load(_room);
    await load(_room);

    // The sync's own message, in the index before the sync is reported.
    final index0 = (await container.read(searchIndexProvider.future))!;
    await index0.add([
      const IndexedMessage(
        eventId: r'$live',
        roomId: _room,
        senderId: '@kai:example.org',
        timestamp: 6000,
        body: 'live.jpg',
        kind: IndexedKind.image,
      ),
    ]);
    client.onSync.add(
      SyncUpdate(
        nextBatch: 'n',
        rooms: RoomsUpdate(
          join: {
            _room: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                limited: true,
                prevBatch: 'g1',
                events: [
                  MatrixEvent(
                    type: 'm.room.message',
                    eventId: r'$live',
                    senderId: '@kai:example.org',
                    originServerTs: DateTime.fromMillisecondsSinceEpoch(6000),
                    content: {'msgtype': 'm.image', 'body': 'live.jpg'},
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    // The chat scrolled up and indexed the gap's newest message itself.
    final index = (await container.read(searchIndexProvider.future))!;
    await index.add([
      const IndexedMessage(
        eventId: r'$new',
        roomId: _room,
        senderId: '@kai:example.org',
        timestamp: 5000,
        body: 'new.jpg',
        kind: IndexedKind.image,
      ),
    ]);

    expect(await load(_room), isTrue);
    expect(await load(_room), isTrue);
    expect(await photos(container), contains(r'$mid'));
    expect(await load(_room), isFalse);
    expect(requestedFrom, ['t1', 't2', 'g1', 'g2']);
  });

  test('nothing is fetched while the index is switched off', () async {
    final container = await start(enabled: false);
    expect(await container.read(loadOlderMediaProvider)(_room), isNull);
    expect(requestedFrom, isEmpty);
  });
}
