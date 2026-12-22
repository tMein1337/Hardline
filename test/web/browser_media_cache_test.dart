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
    final first = browserMediaCache(name);
    await first.write(url(1), media(10), generation: first.generation);
    first.close();

    final second = browserMediaCache(name);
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
    final cache = browserMediaCache(name, maxTotalBytes: 100);
    for (var i = 0; i < 5; i++) {
      await cache.write(url(i), media(25), generation: cache.generation);
    }
    expect(await cache.read(url(0)), isNull);
    expect(await cache.read(url(1)), isNull);
    expect(await cache.read(url(2)), isNotNull);
    expect(await cache.read(url(4)), isNotNull);
  });

  test('a picture loaded while the store empties goes too', () async {
    final cache = browserMediaCache(name);
    final store = await BrowserStore.init(name, media: cache);
    final clearing = store.clear();
    final generation = cache.generation;
    await cache.write(url(1), media(10), generation: generation);
    await clearing;
    expect(await cache.read(url(1)), isNull);
    // A download begun meanwhile and done only now.
    await cache.write(url(2), media(10), generation: generation);
    expect(await cache.read(url(2)), isNull);
    await store.close();
  });
}
