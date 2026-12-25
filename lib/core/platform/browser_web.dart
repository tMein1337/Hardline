// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the web build asks of the browser directly: a lock across tabs,
/// deleting the IndexedDB database of an account's store, small per-account
/// values in localStorage and per-tab ones in sessionStorage, noticing the
/// tab close, the page's base address, reloading it, and downloads.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'browser_media_cache_web.dart';
import 'left_session.dart';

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
  external JSPromise<JSArray<_IdbInfo>> databases();
}

extension type _IdbInfo._(JSObject _) implements JSObject {
  external String? get name;
}

/// The names of this site's IndexedDB databases, or null where the browser
/// cannot list them.
Future<List<String>?> browserDatabaseNames() async {
  try {
    final factory = _indexedDb;
    if (factory == null) return null;
    final infos = await factory.databases().toDart;
    return [for (final info in infos.toDart) ?info.name];
  } catch (_) {
    return null;
  }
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

/// Deletes the IndexedDB database [name] with everything in it, and the
/// account's media cache, which has the same name.
///
/// Waits for the deletion, but not forever: while another tab still has the
/// database open, the browser holds the request back ("blocked") and deletes
/// it once that tab lets go.
///
/// Never throws: it runs in the middle of signing out, which has to finish.
/// What goes wrong is logged.
Future<void> deleteBrowserDatabase(String name) async {
  // Both start at once: as the page goes away, nothing after a wait runs.
  final media = deleteBrowserMediaCache(name);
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
  await done.future;
  await media;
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

@JS('sessionStorage')
external _Storage? get _sessionStorage;

/// The value at [key] in sessionStorage, which belongs to this tab alone and
/// lives as long as it does: through a reload, but not into a new tab.
String? readTabValue(String key) {
  try {
    return _sessionStorage?.getItem(key);
  } catch (_) {
    return null;
  }
}

/// Stores [value] at [key] in sessionStorage; null removes it.
void writeTabValue(String key, String? value) {
  try {
    final storage = _sessionStorage;
    if (storage == null) return;
    if (value == null) {
      storage.removeItem(key);
    } else {
      storage.setItem(key, value);
    }
  } catch (error) {
    debugPrint('Could not store $key for this tab: $error');
  }
}

@JS('window')
external _EventTarget get _window;

@JS('navigation')
external _EventTarget? get _navigation;

extension type _EventTarget._(JSObject _) implements JSObject {
  external void addEventListener(String type, JSFunction listener);
}

extension type _NavigateEvent._(JSObject _) implements JSObject {
  external String get navigationType;
}

extension type _PageTransitionEvent._(JSObject _) implements JSObject {
  external bool get persisted;
}

/// Set while the page is about to load again because it asked to (the app
/// itself, or a script); a reload that does not happen clears it, so a
/// later close is not taken for one.
bool _reloading = false;
Timer? _reloadingTimer;

void _expectReload() {
  _reloading = true;
  _reloadingTimer?.cancel();
  _reloadingTimer = Timer(const Duration(minutes: 1), () => _reloading = false);
}

/// Calls [leave] when the page goes away: the tab closes, it moves on to
/// another address, or it reloads. `reload` is true only for a reload the
/// page asked for (the app, or a script): one from the browser's own button
/// or key looks exactly like closing to the page, since the Navigation API
/// does not report those.
///
/// [leave] runs inside `pagehide`, the last event a page gets for certain,
/// so it may only start work, not wait for any. A page the browser kept in
/// its back-forward cache and shows again calls [back] and then loads anew,
/// so that it starts from what [leave] left behind rather than from the
/// frozen state before it.
void onPageLeave(
  void Function({required bool reload}) leave, {
  required void Function() back,
}) {
  try {
    _navigation?.addEventListener(
      'navigate',
      ((_NavigateEvent event) {
        if (event.navigationType == 'reload') _expectReload();
      }).toJS,
    );
    _navigation?.addEventListener(
      'navigateerror',
      ((JSAny? _) => _reloading = false).toJS,
    );
    _window.addEventListener(
      'pagehide',
      ((JSAny? _) => leave(reload: _reloading)).toJS,
    );
    _window.addEventListener(
      'pageshow',
      ((_PageTransitionEvent event) {
        if (!event.persisted) return;
        back();
        reloadPage();
      }).toJS,
    );
  } catch (error) {
    debugPrint('Could not watch for the page closing: $error');
  }
}

@JS('performance.getEntriesByType')
external JSArray<_NavigationTiming> _performanceEntries(String type);

extension type _NavigationTiming._(JSObject _) implements JSObject {
  external String get type;
}

/// Whether this page was loaded by a reload of the one before, rather than
/// by a new visit, the back or forward buttons, or a restored session.
bool pageWasReloaded() {
  try {
    final entries = _performanceEntries('navigation').toDart;
    return entries.isNotEmpty && entries.first.type == 'reload';
  } catch (_) {
    return false;
  }
}

@JS('document.wasDiscarded')
external bool? get _wasDiscarded;

/// Whether the browser had discarded this tab to save memory and loads it
/// again now that the user came back to it (Chromium only).
bool pageWasDiscarded() {
  try {
    return _wasDiscarded ?? false;
  } catch (_) {
    return false;
  }
}

@JS('fetch')
external JSPromise<JSAny?> _fetch(String url, _FetchInit init);

extension type _FetchInit._(JSObject _) implements JSObject {
  external factory _FetchInit({
    String method,
    JSAny headers,
    bool keepalive,
    String credentials,
  });
}

/// Asks [homeserver] to end the session of [accessToken], in a request the
/// browser finishes even if the page goes away meanwhile (`keepalive`).
/// Nobody waits for the answer. Best effort: a browser may still drop it
/// (older ones have no `keepalive`), so whatever depends on it is tried
/// again by the next start of the app, or by the session worker.
void sendLogout(Uri homeserver, String accessToken) {
  try {
    final url = logoutUrl(homeserver).toString();
    _fetch(
      url,
      _FetchInit(
        method: 'POST',
        headers: {'Authorization': 'Bearer $accessToken'}.jsify()!,
        keepalive: true,
        credentials: 'omit',
      ),
    ).toDart.ignore();
  } catch (error) {
    debugPrint('Could not send the logout: $error');
  }
}

@JS('navigator.serviceWorker')
external _WorkerContainer? get _serviceWorkers;

extension type _WorkerContainer._(JSObject _) implements JSObject {
  external _Worker? get controller;
  external JSPromise<_WorkerRegistration> register(String url);
  external JSPromise<_WorkerRegistration> get ready;
  external void addEventListener(String type, JSFunction listener);
  external void startMessages();
}

extension type _WorkerRegistration._(JSObject _) implements JSObject {
  external _Worker? get active;
}

extension type _Worker._(JSObject _) implements JSObject {
  external void postMessage(JSAny? message);
}

extension type _MessageEvent._(JSObject _) implements JSObject {
  external JSAny? get data;
}

const _tabIdKey = 'hardline.tab.id';

/// Makes sure this tab is the only one with its sessionStorage.
///
/// A tab the browser duplicated starts with a copy of the original's, so it
/// would think the original's accounts its own. Each tab holds a Web Lock
/// named after an id kept there; one that finds the lock taken is the copy,
/// and starts afresh: a new id and none of the tab's values (the [keys], and
/// every key starting with one of [prefixes]).
///
/// A reload keeps its id without asking: the page before it may not have let
/// go of the lock yet, however long that takes. It takes the lock once it is
/// free. A copy of a tab is never loaded as a reload.
Future<void> claimTabStorage(
  List<String> keys, {
  List<String> prefixes = const [],
}) async {
  var id = readTabValue(_tabIdKey);
  if (id != null && pageWasReloaded()) {
    unawaited(_takeTabLockOnceFree('hardline-tab-$id'));
    return;
  }
  if (id != null && await tryBrowserLock('hardline-tab-$id')) return;
  for (final key in keys) {
    writeTabValue(key, null);
  }
  try {
    final tab = _sessionStorage;
    if (tab != null) {
      final stale = [
        for (var i = 0; i < tab.length; i++)
          if (tab.key(i) case final key?
              when prefixes.any((prefix) => key.startsWith(prefix)))
            key,
      ];
      for (final key in stale) {
        tab.removeItem(key);
      }
    }
  } catch (error) {
    debugPrint('Could not clear what the tab kept: $error');
  }
  final random = Random.secure();
  id = [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  writeTabValue(_tabIdKey, id);
  await tryBrowserLock('hardline-tab-$id');
}

Future<void> _takeTabLockOnceFree(String name) async {
  for (var attempt = 0; attempt < 120; attempt++) {
    if (await tryBrowserLock(name)) return;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

_Worker? _sessionWorker;
List<String>? Function() _openDatabases = () => null;

/// Starts `session_worker.js`, which ends the sessions a closed tab handed
/// it (see there). [openDatabases] names the accounts this page has open,
/// by database, or is null while the page has not settled on one yet; the
/// worker asks for them whenever it has a session to settle, and is told on
/// [announceOpenDatabases].
Future<void> startSessionWorker(
  List<String>? Function() openDatabases, {
  required void Function(String database, {required bool expired}) gone,
}) async {
  _openDatabases = openDatabases;
  final workers = _serviceWorkers;
  if (workers == null) return;
  try {
    workers.addEventListener(
      'message',
      ((_MessageEvent event) {
        final data = event.data.dartify();
        if (data is! Map) return;
        if (data['type'] == 'who') announceOpenDatabases();
        if (data case {'type': 'gone', 'database': final String database}) {
          gone(database, expired: data['expired'] == true);
        }
      }).toJS,
    );
    // A new version of the worker took over: it knows nothing yet.
    workers.addEventListener(
      'controllerchange',
      ((JSAny? _) => announceOpenDatabases()).toJS,
    );
    workers.startMessages();
    await workers.register('session_worker.js').toDart;
    final worker = (await workers.ready.toDart).active;
    if (worker == null) return;
    _sessionWorker = worker;
    announceOpenDatabases();
  } catch (error) {
    debugPrint('The session worker did not start: $error');
  }
}

/// The worker in charge now: the page's controller, which follows a new
/// version of the worker, or the one started here before it took control.
_Worker? _currentWorker() {
  try {
    return _serviceWorkers?.controller ?? _sessionWorker;
  } catch (_) {
    return _sessionWorker;
  }
}

/// Tells the session worker which accounts this page has open.
void announceOpenDatabases() {
  final open = _openDatabases();
  if (open == null) return;
  try {
    _currentWorker()?.postMessage({'type': 'hello', 'open': open}.jsify());
  } catch (error) {
    debugPrint('Could not reach the session worker: $error');
  }
}

/// Hands a closing tab's [sessions] to the session worker, which ends each
/// one unless a page of the site has its account open by then (a reload, or
/// another tab). False when there is no worker to hand them to.
bool handSessionsToWorker(List<LeftSession> sessions) {
  final worker = _currentWorker();
  if (worker == null) return false;
  try {
    worker.postMessage(
      {
        'type': 'leave',
        // A reload of this tab says so as soon as it loads
        // (`web/flutter_bootstrap.js`), long before the app runs.
        'tab': ?readTabValue(_tabIdKey),
        'sessions': [
          for (final session in sessions)
            {
              'homeserver': session.homeserver.toString(),
              'token': session.token,
              'database': session.database,
            },
        ],
      }.jsify(),
    );
    return true;
  } catch (error) {
    debugPrint('Could not hand the sessions over: $error');
    return false;
  }
}

/// Moves the localStorage entries under [prefix] into sessionStorage, where
/// they live only as long as the tab: back after a reload, gone with a
/// closed tab.
void stashBrowserValues(String prefix) {
  try {
    final storage = _localStorage;
    final tab = _sessionStorage;
    if (storage == null || tab == null) return;
    final keys = [
      for (var i = 0; i < storage.length; i++)
        if (storage.key(i) case final key? when key.startsWith(prefix)) key,
    ];
    for (final key in keys) {
      final value = storage.getItem(key);
      if (value != null) tab.setItem(key, value);
      storage.removeItem(key);
    }
  } catch (error) {
    debugPrint('Could not stash $prefix*: $error');
  }
}

/// Removes what [stashBrowserValues] put away under [prefix], unused.
void dropStashedValues(String prefix) {
  try {
    final tab = _sessionStorage;
    if (tab == null) return;
    final keys = [
      for (var i = 0; i < tab.length; i++)
        if (tab.key(i) case final key? when key.startsWith(prefix)) key,
    ];
    for (final key in keys) {
      tab.removeItem(key);
    }
  } catch (error) {
    debugPrint('Could not drop $prefix*: $error');
  }
}

/// Moves what [stashBrowserValues] put away under [prefix] back.
void unstashBrowserValues(String prefix) {
  try {
    final storage = _localStorage;
    final tab = _sessionStorage;
    if (storage == null || tab == null) return;
    final keys = [
      for (var i = 0; i < tab.length; i++)
        if (tab.key(i) case final key? when key.startsWith(prefix)) key,
    ];
    for (final key in keys) {
      final value = tab.getItem(key);
      if (value != null) storage.setItem(key, value);
      tab.removeItem(key);
    }
  } catch (error) {
    debugPrint('Could not bring back $prefix*: $error');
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
void reloadPage() {
  _expectReload();
  _reload();
}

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

/// Colours what the browser draws around the app: [background] behind the
/// page, [statusBar] behind a phone's status bar, both as CSS colours, and
/// the browser's own parts to match a [dark] or a light app. The elements are
/// in web/index.html.
void setBrowserPageColors({
  required String background,
  required String statusBar,
  required bool dark,
}) {
  try {
    _querySelector('html')?.setAttribute(
      'style',
      'background-color:$background;color-scheme:${dark ? 'dark' : 'light'};',
    );
    _querySelector(
      '#status-edge',
    )?.setAttribute('style', 'background-color:$statusBar;');
    _querySelector(
      'meta[name="theme-color"]',
    )?.setAttribute('content', statusBar);
  } catch (_) {
    // Only the surroundings keep their colour.
  }
}
