// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The browser side of [MediaCache]: one named cache of the Cache API per
/// account, and requests that leave nothing in the browser's HTTP cache.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../matrix/media_cache.dart';
import '../matrix/media_limit.dart';

@JS('caches')
external _CacheStorage? get _caches;

extension type _CacheStorage._(JSObject _) implements JSObject {
  external JSPromise<_Cache> open(String name);
  external JSPromise<JSBoolean> delete(String name);
}

extension type _Cache._(JSObject _) implements JSObject {
  external JSPromise<_Response?> match(String url);
  external JSPromise<JSAny?> put(String url, _Response response);
  external JSPromise<JSBoolean> delete(_Request request);
  external JSPromise<JSArray<_Request>> keys();
}

extension type _Request._(JSObject _) implements JSObject {}

@JS('Headers')
extension type _Headers._(JSObject _) implements JSObject {
  external factory _Headers();
  external String? get(String name);
  external void set(String name, String value);
  external void forEach(JSFunction callback);
}

@JS('Response')
extension type _Response._(JSObject _) implements JSObject {
  external factory _Response(JSAny? body, _ResponseInit init);
  external int get status;
  external String get statusText;
  external _Headers get headers;
  external _Body? get body;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

extension type _ResponseInit._(JSObject _) implements JSObject {
  external factory _ResponseInit({_Headers headers});
}

extension type _Body._(JSObject _) implements JSObject {
  external _Reader getReader();
}

extension type _Reader._(JSObject _) implements JSObject {
  external JSPromise<_Chunk> read();
  external JSPromise<JSAny?> cancel();
}

extension type _Chunk._(JSObject _) implements JSObject {
  external bool get done;
  external JSUint8Array? get value;
}

@JS('AbortController')
extension type _AbortController._(JSObject _) implements JSObject {
  external factory _AbortController();
  external JSObject get signal;
  external void abort();
}

extension type _FetchInit._(JSObject _) implements JSObject {
  external factory _FetchInit({
    String cache,
    String credentials,
    _Headers headers,
    JSObject signal,
  });
}

@JS('fetch')
external JSPromise<_Response> _fetch(String url, _FetchInit init);

/// When an entry was kept, in milliseconds since the epoch.
const _keptAtHeader = 'x-hardline-kept-at';

/// As long as Synapse lets a browser keep media.
const _keepFor = Duration(days: 1);

/// The media cache [name], which is the account's database name:
/// `web/session_worker.js` deletes both by it.
MediaCache browserMediaCache(String name) => _BrowserMediaCache(name);

/// Deletes the media cache [name]. Never throws, as `deleteBrowserDatabase`.
Future<void> deleteBrowserMediaCache(String name) async {
  try {
    await _caches?.delete(name).toDart;
  } catch (error) {
    debugPrint('Could not delete the media of $name: $error');
  }
}

class _BrowserMediaCache implements MediaCache {
  _BrowserMediaCache(this._name) {
    unawaited(_dropOld());
  }

  final String _name;
  var _closed = false;
  Future<_Cache?>? _opened;
  DateTime? _swept;

  @override
  int generation = 0;

  /// Null where the browser has no Cache API or refuses it (some private
  /// windows).
  Future<_Cache?> _open() => _opened ??= () async {
    try {
      return await _caches?.open(_name).toDart;
    } catch (error) {
      debugPrint('No media cache: $error');
      return null;
    }
  }();

  @override
  Future<CachedMedia?> read(Uri url) async {
    if (_closed) return null;
    try {
      final cache = await _open();
      final response = await cache?.match('$url').toDart;
      if (response == null || _isOld(response)) return null;
      final bytes = (await response.arrayBuffer().toDart).toDart.asUint8List();
      return (bytes: bytes, contentType: response.headers.get('content-type'));
    } catch (error) {
      debugPrint('Could not read the media cache: $error');
      return null;
    }
  }

  @override
  Future<void> write(
    Uri url,
    CachedMedia media, {
    required int generation,
  }) async {
    try {
      if (_closed || generation != this.generation) return;
      final cache = await _open();
      // Emptied or closed meanwhile. Past this check, a `put` on a cache that
      // is deleted under it goes with that cache.
      if (cache == null || _closed || generation != this.generation) return;
      final headers = _Headers()
        ..set(_keptAtHeader, '${DateTime.now().millisecondsSinceEpoch}');
      if (media.contentType case final type?) headers.set('content-type', type);
      await cache
          .put(
            '$url',
            _Response(media.bytes.toJS, _ResponseInit(headers: headers)),
          )
          .toDart;
    } catch (error) {
      // The site's storage is full, mostly.
      debugPrint('Could not keep media: $error');
    }
    // For a tab that stays open for days.
    final swept = _swept;
    if (swept != null &&
        DateTime.now().difference(swept) > const Duration(hours: 1)) {
      unawaited(_dropOld());
    }
  }

  @override
  Future<void> clear() async {
    generation++;
    // The handle belongs to the deleted cache; the next use opens a new one.
    _opened = null;
    await deleteBrowserMediaCache(_name);
  }

  @override
  void close() {
    _closed = true;
    generation++;
  }

  static bool _isOld(_Response response) {
    final keptAt = int.tryParse(response.headers.get(_keptAtHeader) ?? '');
    if (keptAt == null) return true;
    final age = DateTime.now().millisecondsSinceEpoch - keptAt;
    return age < 0 || age > _keepFor.inMilliseconds;
  }

  Future<void> _dropOld() async {
    _swept = DateTime.now();
    try {
      final cache = await _open();
      if (cache == null) return;
      for (final request in (await cache.keys().toDart).toDart) {
        if (_closed) return;
        final response = await cache.matchRequest(request).toDart;
        if (response != null && _isOld(response)) {
          await cache.delete(request).toDart;
        }
      }
    } catch (error) {
      debugPrint('Could not clear out old media: $error');
    }
  }
}

extension on _Cache {
  @JS('match')
  external JSPromise<_Response?> matchRequest(_Request request);
}

/// [inner], with media downloads sent so that the browser neither answers
/// them from its HTTP cache nor keeps them there. `package:http` has no way
/// to ask for that.
http.Client noStoreMediaClient(http.Client inner) => _NoStoreClient(inner);

class _NoStoreClient extends http.BaseClient {
  _NoStoreClient(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method != 'GET' ||
        !MediaLimitHttpClient.isMediaDownload(request.url)) {
      return _inner.send(request);
    }
    request.finalize();
    final abort = _AbortController();
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(abortTrigger.whenComplete(() => abort.abort()));
    }
    final headers = _Headers();
    for (final MapEntry(:key, :value) in request.headers.entries) {
      headers.set(key, value);
    }
    final _Response response;
    try {
      response = await _fetch(
        '${request.url}',
        _FetchInit(
          cache: 'no-store',
          credentials: 'same-origin',
          headers: headers,
          signal: abort.signal,
        ),
      ).toDart;
    } catch (error) {
      throw http.ClientException('$error', request.url);
    }
    final received = <String, String>{};
    response.headers.forEach(
      ((String value, String name, JSAny? _) {
        received[name.toLowerCase()] = value;
      }).toJS,
    );
    return http.StreamedResponse(
      _read(response.body, abort, request.url),
      response.status,
      contentLength: int.tryParse(received['content-length'] ?? ''),
      request: request,
      headers: received,
      reasonPhrase: response.statusText,
    );
  }

  /// [body], read only as fast as it is listened to; cancelling ends the
  /// download, even one nobody has read from yet.
  static Stream<List<int>> _read(_Body? body, _AbortController abort, Uri url) {
    var cancelled = false;
    Completer<void>? resumed;
    final controller = StreamController<List<int>>(sync: true);
    Future<void> pump() async {
      try {
        final reader = body?.getReader();
        while (reader != null && !cancelled) {
          final chunk = await reader.read().toDart;
          if (cancelled || chunk.done) break;
          controller.add(chunk.value!.toDart);
          if (controller.isPaused) await (resumed ??= Completer()).future;
        }
      } catch (error, stack) {
        if (!cancelled) {
          controller.addError(http.ClientException('$error', url), stack);
        }
      }
      await controller.close();
    }

    void resume() {
      resumed?.complete();
      resumed = null;
    }

    controller
      ..onListen = (() => unawaited(pump()))
      ..onResume = resume
      ..onCancel = () {
        cancelled = true;
        // Harmless after the last byte.
        abort.abort();
        resume();
      };
    return controller.stream;
  }

  @override
  void close() => _inner.close();
}
