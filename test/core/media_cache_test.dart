// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/media_cache.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _media = Uri.parse(
  'https://example.org/_matrix/client/v1/media/thumbnail/example.org/abc'
  '?width=40&height=40',
);

class _MemoryCache implements MediaCache {
  final entries = <Uri, CachedMedia>{};

  @override
  int generation = 0;

  @override
  Future<CachedMedia?> read(Uri url) async => entries[url];

  @override
  Future<void> write(
    Uri url,
    CachedMedia media, {
    required int generation,
  }) async {
    if (generation == this.generation) entries[url] = media;
  }

  @override
  Future<void> clear() async {
    generation++;
    entries.clear();
  }

  @override
  void resume() {}

  @override
  Future<void> suspend() => clear();

  @override
  void close() => generation++;
}

void main() {
  late _MemoryCache cache;
  late int requests;

  setUp(() {
    cache = _MemoryCache();
    requests = 0;
  });

  MediaCacheHttpClient client(
    Stream<List<int>> Function() body, {
    int status = 200,
    int? announce,
    int maxBytes = 1000,
  }) => MediaCacheHttpClient(
    MockClient.streaming((request, _) async {
      requests++;
      return http.StreamedResponse(
        body(),
        status,
        contentLength: announce,
        headers: {'content-type': 'image/png'},
      );
    }),
    cache,
    maxBytes: maxBytes,
  );

  Stream<List<int>> bytes(int count) => Stream.fromIterable([
    Uint8List(count ~/ 2)..fillRange(0, count ~/ 2, 7),
    Uint8List(count - count ~/ 2),
  ]);

  test('asks the server once, then answers from the cache', () async {
    final http = client(() => bytes(100));
    final first = await http.get(_media);
    await pumpEventQueue();
    final second = await http.get(_media);

    expect(requests, 1);
    expect(second.bodyBytes, first.bodyBytes);
    expect(second.headers['content-type'], 'image/png');
  });

  test('keeps nothing but media', () async {
    final http = client(() => bytes(100));
    final sync = Uri.parse('https://example.org/_matrix/client/v3/sync');
    await http.get(sync);
    await http.get(sync);
    await http.post(_media);
    await pumpEventQueue();

    expect(requests, 3);
    expect(cache.entries, isEmpty);
  });

  test('keeps no error, nothing too large and nothing broken off', () async {
    await client(() => bytes(100), status: 404).get(_media);
    await client(() => bytes(2000)).get(_media);
    await client(() => bytes(2000), announce: 2000).get(_media);
    await expectLater(
      client(() async* {
        yield Uint8List(10);
        throw StateError('connection lost');
      }).get(_media),
      throwsStateError,
    );
    await pumpEventQueue();

    expect(cache.entries, isEmpty);
  });

  test('a download that outlives logging out is not kept', () async {
    final body = StreamController<List<int>>();
    final response = client(() => body.stream).get(_media);
    await pumpEventQueue();
    body.add(Uint8List(10));
    await cache.clear();
    await body.close();

    expect((await response).bodyBytes, hasLength(10));
    await pumpEventQueue();
    expect(cache.entries, isEmpty);
  });

  test('cancelling before the first chunk reaches the download', () async {
    var cancelled = false;
    final body = StreamController<List<int>>(onCancel: () => cancelled = true);
    final response = await client(
      () => body.stream,
    ).send(http.Request('GET', _media));
    await response.stream.listen(null).cancel();

    expect(cancelled, isTrue);
  });
}
