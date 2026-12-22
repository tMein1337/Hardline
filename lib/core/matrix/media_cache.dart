// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The web build's own cache for media from the homeserver.
///
/// A homeserver may let the browser keep what it serves (Synapse says
/// `Cache-Control: public` for a day), and the browser's HTTP cache is out of
/// the app's reach: pictures stayed in it after logging out. So media goes
/// past the HTTP cache (`noStoreClient`) and into a cache per account, which
/// goes with the account's database.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'media_limit.dart';

/// A response body as the server sent it: still encrypted for an attachment
/// from an encrypted room.
typedef CachedMedia = ({Uint8List bytes, String? contentType});

/// Where one account's media is kept. No method throws: without a working
/// cache, media is loaded again.
abstract interface class MediaCache {
  /// Goes up whenever the cache is emptied or closed. A download started
  /// before that must not be written after it.
  int get generation;

  Future<CachedMedia?> read(Uri url);

  /// Keeps [media], unless [generation] is no longer the current one.
  Future<void> write(Uri url, CachedMedia media, {required int generation});

  Future<void> clear();

  /// Keeps media from now on: there is a session. A new cache does not until
  /// this is called.
  void resume();

  /// Empties the cache, and keeps nothing more until [resume]: the session
  /// is over, though pictures may still be loading.
  Future<void> suspend();

  /// Nothing is read or written any more. What is there stays.
  void close();
}

/// Answers media downloads from [_cache], and fills it from the ones that
/// have to go to the server. Everything else passes through.
class MediaCacheHttpClient extends http.BaseClient {
  MediaCacheHttpClient(this._inner, this._cache, {required this.maxBytes});

  final http.Client _inner;
  final MediaCache _cache;

  /// Anything larger is loaded again each time rather than kept.
  final int maxBytes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url;
    if (request.method != 'GET' || !MediaLimitHttpClient.isMediaDownload(url)) {
      return _inner.send(request);
    }
    final generation = _cache.generation;
    final cached = await _cache.read(url);
    if (cached != null) {
      return http.StreamedResponse(
        Stream.value(cached.bytes),
        200,
        contentLength: cached.bytes.length,
        request: request,
        headers: {'content-type': ?cached.contentType},
      );
    }
    final response = await _inner.send(request);
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > maxBytes) {
      return response;
    }

    // Null once the body is not to be kept: too large, or broken off.
    BytesBuilder? kept = BytesBuilder(copy: false);
    // A transformer rather than a generator: cancelling reaches the download
    // even before the first chunk.
    final body = response.stream.transform(
      StreamTransformer<List<int>, List<int>>.fromHandlers(
        handleData: (chunk, sink) {
          if (kept case final bytes?) {
            bytes.add(chunk);
            if (bytes.length > maxBytes) kept = null;
          }
          sink.add(chunk);
        },
        handleError: (error, stack, sink) {
          kept = null;
          sink.addError(error, stack);
        },
        handleDone: (sink) {
          if (kept case final bytes? when bytes.isNotEmpty) {
            unawaited(
              _cache.write(url, (
                bytes: bytes.takeBytes(),
                contentType: response.headers['content-type'],
              ), generation: generation),
            );
          }
          sink.close();
        },
      ),
    );
    return http.StreamedResponse(
      body,
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
