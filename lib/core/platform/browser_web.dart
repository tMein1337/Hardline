// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the web build asks of the browser directly: a lock across tabs,
/// deleting the IndexedDB database of an account's store, small per-account
/// values in localStorage, the page's base address, reloading it, and
/// downloads.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';

@JS('navigator.locks')
external _LockManager? get _locks;

extension type _LockManager._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> request(
    String name,
    _LockOptions options,
    JSFunction callback,
  );
  external JSPromise<_LockSnapshot> query();
}

extension type _LockSnapshot._(JSObject _) implements JSObject {
  external JSArray<_LockInfo> get held;
}

extension type _LockInfo._(JSObject _) implements JSObject {
  external String get name;
}

extension type _LockOptions._(JSObject _) implements JSObject {
  external factory _LockOptions({bool ifAvailable});
}

@JS('indexedDB')
external _IdbFactory? get _indexedDb;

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
/// operating system does for the desktop's lock files. Without Web Locks
/// (a page not served over HTTPS, or a browser from before 2022) there is no
/// lock: `main` checks [browserHasLocks] first and does not start there.
Future<bool> tryBrowserLock(String name) async {
  if (_held.containsKey(name)) return true;
  // Given back a moment ago, and the browser may not have let go yet.
  await _releasing[name];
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
  if (locks == null) return false;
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
          // Refused outright (an opaque origin, a document no longer
          // active): no lock, so no account.
          onError: (_) {
            if (!granted.isCompleted) granted.complete(false);
          },
        );
  } catch (_) {
    return false;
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
  final released = _releasing[name] = held.released;
  await released;
  if (identical(_releasing[name], released)) _releasing.remove(name);
}

final _releasing = <String, Future<void>>{};

/// Whether some tab of this site, this one included, holds the Web Lock
/// [name]. Asks without taking it, so a look never stands in anyone's way.
/// When the browser cannot say, the answer is yes: it is the safe one for the
/// callers, which then leave the account alone.
Future<bool> browserLockHeld(String name) async {
  final locks = _locks;
  if (locks == null) return true;
  try {
    final snapshot = await locks.query().toDart;
    return snapshot.held.toDart.any((lock) => lock.name == name);
  } catch (_) {
    return true;
  }
}

/// Whether this page can keep tabs apart at all: Web Locks exist only on
/// pages served over HTTPS (or from this computer).
bool browserHasLocks() => _locks != null;

/// Deletes the IndexedDB database [name], and everything in it.
///
/// Waits for the deletion, but not forever: while another tab still has the
/// database open, the browser holds the request back ("blocked") and deletes
/// it once that tab lets go.
///
/// Never throws: it runs in the middle of signing out, which has to finish.
/// What goes wrong is logged.
Future<void> deleteBrowserDatabase(String name) {
  final done = Completer<void>();
  void finish([String? problem]) {
    if (problem != null) debugPrint('Could not delete $name: $problem');
    if (!done.isCompleted) done.complete();
  }

  try {
    final factory = _indexedDb;
    if (factory == null) {
      finish('this browser has no IndexedDB');
    } else {
      final request = factory.deleteDatabase(name);
      request.onsuccess = ((JSAny? _) => finish()).toJS;
      request.onerror = ((JSAny? _) => finish('the browser refused')).toJS;
      request.onblocked = ((JSAny? _) => finish()).toJS;
    }
  } catch (error) {
    finish('$error');
  }
  return done.future;
}

@JS('localStorage')
external _Storage? get _localStorage;

extension type _Storage._(JSObject _) implements JSObject {
  external int get length;
  external String? key(int index);
  external String? getItem(String key);
  external void setItem(String key, String value);
  external void removeItem(String key);
}

/// The value at [key] in localStorage, or null.
String? readBrowserValue(String key) {
  try {
    return _localStorage?.getItem(key);
  } catch (_) {
    return null;
  }
}

/// Stores [value] at [key] in localStorage; null removes it.
///
/// Storage that is full or blocked (private browsing, site data turned off)
/// loses the value, which is logged; the app goes on without it.
void writeBrowserValue(String key, String? value) {
  try {
    final storage = _localStorage;
    if (storage == null) return;
    if (value == null) {
      storage.removeItem(key);
    } else {
      storage.setItem(key, value);
    }
  } catch (error) {
    debugPrint('Could not store $key: $error');
  }
}

/// Removes every localStorage entry whose key starts with [prefix].
void removeBrowserValues(String prefix) {
  try {
    final storage = _localStorage;
    if (storage == null) return;
    final keys = [
      for (var i = 0; i < storage.length; i++)
        if (storage.key(i) case final key? when key.startsWith(prefix)) key,
    ];
    for (final key in keys) {
      storage.removeItem(key);
    }
  } catch (error) {
    debugPrint('Could not remove $prefix*: $error');
  }
}

@JS('document.baseURI')
external String get _baseUri;

/// The address relative paths of the page resolve against: its `<base href>`,
/// which is where the page's own scripts load `pkg/` and the rest from.
Uri browserBaseUri() => Uri.parse(_baseUri);

@JS('location.reload')
external void _reload();

/// Loads the page again, which starts the app from the beginning.
void reloadPage() => _reload();

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSUint8Array> parts, _BlobOptions options);
}

extension type _BlobOptions._(JSObject _) implements JSObject {
  external factory _BlobOptions({String type});
}

@JS('URL.createObjectURL')
external String _createObjectUrl(_Blob blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(String url);

@JS('document.createElement')
external _Anchor _createElement(String tag);

extension type _Anchor._(JSObject _) implements JSObject {
  external set href(String value);
  external set download(String value);
  external void click();
}

/// Hands [bytes] to the browser as a download named [name].
///
/// Always as `application/octet-stream`, whatever the file claims to be: a
/// `blob:` address belongs to this page's origin, and a browser that opens it
/// instead of downloading it (some home-screen web apps do) would otherwise
/// run an HTML file someone sent with the app's access to its tokens and
/// keys. The object URL is given back once the browser has had time to take
/// the bytes, so a saved file does not stay in the tab's memory.
void downloadBytes(Uint8List bytes, String name) {
  final blob = _Blob(
    [bytes.toJS].toJS,
    _BlobOptions(type: 'application/octet-stream'),
  );
  final url = _createObjectUrl(blob);
  _createElement('a')
    ..href = url
    ..download = name
    ..click();
  Timer(const Duration(minutes: 1), () => _revokeObjectUrl(url));
}

@JS('document.querySelector')
external _Element? _querySelector(String selector);

@JS('document.body')
external _Element? get _body;

@JS('document.createElement')
external _Element _createBlock(String tag);

@JS('getComputedStyle')
external _Style _computedStyle(_Element element);

extension type _Element._(JSObject _) implements JSObject {
  external String? getAttribute(String name);
  external void setAttribute(String name, String value);
  external void append(_Element child);
}

extension type _Style._(JSObject _) implements JSObject {
  external String get paddingTop;
  external String get paddingRight;
  external String get paddingBottom;
  external String get paddingLeft;
}

_Element? _safeAreaProbe;

/// How far the notch, the status bar and the home indicator reach into the
/// page, as (top, right, bottom, left) in CSS pixels; zeros where nothing
/// does, which is any browser that is not a phone's.
///
/// Flutter's own viewport tag leaves the page inside the safe area, with
/// the browser's colour around it; a web app on the home screen should reach
/// every edge and keep only its controls clear. So the tag is told to cover
/// the screen, and a hidden element reads the insets the browser then
/// reports through CSS, which Flutter does not pass on by itself.
({double top, double right, double bottom, double left}) browserSafeArea() {
  const none = (top: 0.0, right: 0.0, bottom: 0.0, left: 0.0);
  try {
    final meta = _querySelector('meta[name="viewport"]');
    final content = meta?.getAttribute('content');
    if (meta != null && content != null && !content.contains('viewport-fit')) {
      meta.setAttribute('content', '$content, viewport-fit=cover');
    }
    var probe = _safeAreaProbe;
    if (probe == null) {
      final body = _body;
      if (body == null) return none;
      probe = _safeAreaProbe = _createBlock('div');
      probe.setAttribute(
        'style',
        'position:fixed;top:0;left:0;width:0;height:0;'
            'visibility:hidden;pointer-events:none;'
            'padding:env(safe-area-inset-top) env(safe-area-inset-right) '
            'env(safe-area-inset-bottom) env(safe-area-inset-left);',
      );
      body.append(probe);
    }
    final style = _computedStyle(probe);
    double px(String value) =>
        double.tryParse(value.replaceAll('px', '').trim()) ?? 0;
    return (
      top: px(style.paddingTop),
      right: px(style.paddingRight),
      bottom: px(style.paddingBottom),
      left: px(style.paddingLeft),
    );
  } catch (_) {
    return none;
  }
}
