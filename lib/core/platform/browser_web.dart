// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the web build asks of the browser directly: a lock across tabs and
/// deleting the IndexedDB database for an account's store, and the page's
/// base address.
library;

import 'dart:async';
import 'dart:js_interop';

@JS('navigator.locks')
external _LockManager? get _locks;

extension type _LockManager._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> request(
    String name,
    _LockOptions options,
    JSFunction callback,
  );
}

extension type _LockOptions._(JSObject _) implements JSObject {
  external factory _LockOptions({bool ifAvailable});
}

@JS('indexedDB')
external _IdbFactory get _indexedDb;

extension type _IdbFactory._(JSObject _) implements JSObject {
  external _IdbRequest deleteDatabase(String name);
}

extension type _IdbRequest._(JSObject _) implements JSObject {
  external set onsuccess(JSFunction handler);
  external set onerror(JSFunction handler);
  external set onblocked(JSFunction handler);
}

/// The locks this tab holds, by name: how to let go of each, and the
/// request, which settles once the browser has.
final _held = <String, ({Completer<void> release, Future<void> released})>{};

/// Takes the Web Lock [name] if no other tab of this site has it.
///
/// A Web Lock is held until the promise its callback returned settles, and
/// the browser lets go of it when the tab closes or crashes, the way the
/// operating system does for the desktop's lock files. Browsers without Web
/// Locks (older ones, or a page not served over HTTPS) get no lock: the app
/// still runs there, unguarded, as before.
Future<bool> tryBrowserLock(String name) async {
  if (_held.containsKey(name)) return true;
  // A second call while the first is still waiting for the browser would send
  // a second request, which the first one's lock refuses. It waits for the
  // first one's answer instead.
  // (A block, not an arrow: `remove` returns this very future, and
  // `whenComplete` would wait for it, that is for itself.)
  return _pending[name] ??= _request(name).whenComplete(() {
    _pending.remove(name);
  });
}

final _pending = <String, Future<bool>>{};

Future<bool> _request(String name) async {
  final locks = _locks;
  if (locks == null) return true;
  final granted = Completer<bool>();
  final release = Completer<void>();
  JSAny? onLock(JSAny? lock) {
    if (lock == null) {
      granted.complete(false);
      return null;
    }
    granted.complete(true);
    return release.future.toJS;
  }

  final Future<void> released;
  try {
    released = locks
        .request(name, _LockOptions(ifAvailable: true), onLock.toJS)
        .toDart
        .then(
          (_) {},
          // Refused outright (an opaque origin, a document no longer active):
          // then there is no lock to have, as without Web Locks at all.
          onError: (_) {
            if (!granted.isCompleted) granted.complete(true);
          },
        );
  } catch (_) {
    return true;
  }
  final ok = await granted.future;
  if (ok) _held[name] = (release: release, released: released);
  return ok;
}

/// Gives the Web Lock [name] back, and returns once the browser has. Nothing
/// happens if this tab does not hold it.
Future<void> releaseBrowserLock(String name) async {
  final held = _held.remove(name);
  if (held == null) return;
  if (!held.release.isCompleted) held.release.complete();
  await held.released;
}

/// Deletes the IndexedDB database [name], and everything in it.
///
/// Waits for the deletion, but not forever: while another tab still has the
/// database open, the browser holds the request back ("blocked") and deletes
/// it once that tab lets go.
Future<void> deleteBrowserDatabase(String name) {
  final done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  final request = _indexedDb.deleteDatabase(name);
  request.onsuccess = ((JSAny? _) => finish()).toJS;
  request.onerror = ((JSAny? _) => finish()).toJS;
  request.onblocked = ((JSAny? _) => finish()).toJS;
  return done.future;
}

@JS('document.baseURI')
external String get _baseUri;

/// The address relative paths of the page resolve against: its `<base href>`,
/// which is where the page's own scripts load `pkg/` and the rest from.
Uri browserBaseUri() => Uri.parse(_baseUri);
