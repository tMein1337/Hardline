// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// The desktop side of `browser_media_cache_web.dart`, where the callers never
// get to: the desktop keeps media in the account's own database.

import 'package:http/http.dart' as http;

import '../matrix/media_cache.dart';

MediaCache browserMediaCache(String name) =>
    throw UnsupportedError('Only in a browser');

Future<void> deleteBrowserMediaCache(String name) async {}

Future<List<String>> browserMediaCacheNames() async => const [];

http.Client noStoreMediaClient(http.Client inner) => inner;
