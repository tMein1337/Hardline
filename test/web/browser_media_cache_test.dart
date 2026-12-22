// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/media_cache.dart';
import 'package:hardline/core/platform/browser_media_cache_web.dart';
import 'package:hardline/core/storage/browser_store.dart';

void main() {
  const name = 'media_cache_test';
  Uri url(int i) => Uri.parse('https://example.org/media/$i');
  CachedMedia media(int size) =>
      (bytes: Uint8List(size), contentType: 'image/png');

  setUp(() => deleteBrowserMediaCache(name));
  tearDown(() => deleteBrowserMediaCache(name));

  test('keeps media across instances, until it is cleared', () async {
    final first = browserMediaCache(name)..resume();
    await first.write(url(1), media(10), generation: first.generation);
    first.close();

    final second = browserMediaCache(name)..resume();
    final read = await second.read(url(1));
    expect(read?.bytes, hasLength(10));
    expect(read?.contentType, 'image/png');

    final before = second.generation;
    await second.clear();
    await second.write(url(2), media(10), generation: before);
    expect(await second.read(url(1)), isNull);
    expect(await second.read(url(2)), isNull);
  });

  test('drops the oldest once it is full', () async {
    final cache = browserMediaCache(name, maxTotalBytes: 100)..resume();
    for (var i = 0; i < 5; i++) {
      await cache.write(url(i), media(25), generation: cache.generation);
    }
    expect(await cache.read(url(0)), isNull);
    expect(await cache.read(url(1)), isNull);
    expect(await cache.read(url(2)), isNotNull);
    expect(await cache.read(url(4)), isNotNull);
  });

  test('nothing is kept without a session', () async {
    final cache = browserMediaCache(name);
    final store = await BrowserStore.init(name, media: cache);
    addTearDown(store.close);
    Future<bool> keeps(int i) async {
      await cache.write(url(i), media(10), generation: cache.generation);
      return await cache.read(url(i)) != null;
    }

    expect(await store.getClient(name), isNull);
    expect(await keeps(1), isFalse);
    await store.insertClient(
      name,
      'https://example.org',
      'token',
      null,
      null,
      '@alice:example.org',
      'DEVICE',
      null,
      null,
      null,
      null,
    );
    expect(await keeps(2), isTrue);

    // The session is there until the store is empty, and the pictures on
    // screen may go on loading after it.
    final reading = store.getClient(name);
    final clearing = store.clear();
    await store.getClient(name);
    await reading;
    expect(await keeps(3), isFalse);
    await clearing;
    expect(await keeps(4), isFalse);
    expect(await browserMediaCacheNames(), isNot(contains(name)));
  });
}
