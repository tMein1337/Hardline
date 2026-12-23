// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The web build's side of `browser_push.dart`: the Push, Notifications and
/// Badging APIs, and what `web/push_worker.js` leaves for the page.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

import 'browser_push.dart';
import 'browser_web.dart';

export 'browser_push.dart' hide browserPush;

PushBrowser? browserPush() => _push;

final _push = _WebPushBrowser();

/// The cache and entry a clicked notification is left in
/// (`web/push_worker.js`).
const _cacheName = 'hardline-push';
const _clicked = 'clicked';
String _accountEntry(String account) =>
    'push-account/${Uri.encodeComponent(account)}';
String _expiredEntry(String database) =>
    'expired/${Uri.encodeComponent(database)}';

/// In localStorage while the subscription is to end: should that fail, the
/// next account to subscribe does it first.
const _toEnd = 'hardline.push_end';

/// In localStorage: the accounts it may have to end for, still being asked
/// about.
const _inDoubt = 'hardline.push_in_doubt';

/// How long to wait for the push service.
const _patience = Duration(seconds: 20);

String _leftKey(String account) => 'hardline.push_left.$account';

/// A click older than this is not acted on: the page it was meant to open
/// never started, and the person has long moved on.
const _clickFor = Duration(minutes: 2);

@JS('window')
external JSObject get _window;

@JS('navigator')
external _Navigator get _navigator;

extension type _Navigator._(JSObject _) implements JSObject {
  external String get userAgent;
  external int? get maxTouchPoints;

  /// Only in Safari: whether this is a web app from the Home Screen.
  external bool? get standalone;
  external _Workers? get serviceWorker;
  external _Permissions? get permissions;
  external JSPromise<JSAny?> setAppBadge(int count);
  external JSPromise<JSAny?> clearAppBadge();
}

extension type _Permissions._(JSObject _) implements JSObject {
  external JSPromise<_PermissionStatus> query(_PermissionName name);
}

extension type _PermissionName._(JSObject _) implements JSObject {
  external factory _PermissionName({String name});
}

extension type _PermissionStatus._(JSObject _) implements JSObject {
  external void addEventListener(String type, JSFunction listener);
}

extension type _Workers._(JSObject _) implements JSObject {
  external JSPromise<_Registration> get ready;
  external void addEventListener(String type, JSFunction listener);
}

extension type _Registration._(JSObject _) implements JSObject {
  external _PushManager get pushManager;
  external JSPromise<JSArray<_Notification>> getNotifications();
}

extension type _PushManager._(JSObject _) implements JSObject {
  external JSPromise<_Subscription?> getSubscription();
  external JSPromise<_Subscription> subscribe(_SubscribeOptions options);
}

extension type _SubscribeOptions._(JSObject _) implements JSObject {
  external factory _SubscribeOptions({
    bool userVisibleOnly,
    JSUint8Array applicationServerKey,
  });
}

extension type _Subscription._(JSObject _) implements JSObject {
  external String get endpoint;
  external _SubscriptionOptions? get options;
  external JSArrayBuffer? getKey(String name);
  external JSPromise<JSBoolean> unsubscribe();
}

extension type _SubscriptionOptions._(JSObject _) implements JSObject {
  external JSArrayBuffer? get applicationServerKey;
}

extension type _Notification._(JSObject _) implements JSObject {
  external JSAny? get data;
  external void close();
}

@JS('Notification.permission')
external String get _permission;

@JS('Notification.requestPermission')
external JSPromise<JSString> _requestPermission();

@JS('fetch')
external JSPromise<_Response> _fetch(String url, _FetchOptions options);

extension type _FetchOptions._(JSObject _) implements JSObject {
  external factory _FetchOptions({String cache});
}

@JS('Response')
extension type _Response._(JSObject _) implements JSObject {
  external factory _Response(String body);
  external bool get ok;
  external int get status;
  external JSPromise<JSString> text();
}

@JS('caches')
external _Caches? get _caches;

extension type _Caches._(JSObject _) implements JSObject {
  external JSPromise<_Cache> open(String name);
}

extension type _Cache._(JSObject _) implements JSObject {
  external JSPromise<_Response?> match(String key);
  external JSPromise<JSBoolean> delete(String key);
  external JSPromise<JSAny?> put(String key, _Response response);
  external JSPromise<JSArray<_Request>> keys();
}

extension type _Request._(JSObject _) implements JSObject {
  external String get url;
}

@JS('navigator.locks')
external _Locks get _locks;

extension type _Locks._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> request(String name, JSFunction callback);
}

/// The lock under which the worker and the pages change the accounts'
/// entries, and the one under which pages change the subscription.
const _entries = _cacheName;
const _subscription = 'hardline-push-subscription';
const _asking = 'hardline-push-asking';

/// Runs [action] while nobody else holds the lock [name].
Future<T> _locked<T>(String name, Future<T> Function() action) async {
  late T result;
  await _locks
      .request(
        name,
        ((JSAny? _) => action().then((value) {
          result = value;
        }).toJS).toJS,
      )
      .toDart;
  return result;
}

@JS('BroadcastChannel')
extension type _Channel._(JSObject _) implements JSObject {
  external factory _Channel(String name);
  external void postMessage(JSAny? message);
  external void addEventListener(String type, JSFunction listener);
}

extension type _Port._(JSObject _) implements JSObject {
  external void postMessage(JSAny? message);
}

@JS('performance.timeOrigin')
external double get _timeOrigin;

@JS('document')
external _Document get _document;

extension type _Document._(JSObject _) implements JSObject {
  external String get visibilityState;
  external bool hasFocus();
  external void addEventListener(String type, JSFunction listener);
}

extension type _MessageEvent._(JSObject _) implements JSObject {
  external JSAny? get data;
  external JSArray<_Port> get ports;
}

class _WebPushBrowser implements PushBrowser {
  @override
  bool get supported =>
      _navigator.serviceWorker != null &&
      _window.has('PushManager') &&
      _window.has('Notification');

  @override
  bool get needsHomeScreen =>
      device != PushDevice.other && !(_navigator.standalone ?? false);

  @override
  late final PushDevice device = () {
    final agent = _navigator.userAgent;
    if (agent.contains('iPhone')) return PushDevice.iphone;
    // An iPad says it is a Mac, which has no touch screen.
    if (agent.contains('iPad') ||
        (agent.contains('Macintosh') && (_navigator.maxTouchPoints ?? 0) > 1)) {
      return PushDevice.ipad;
    }
    return PushDevice.other;
  }();

  @override
  PushPermission get permission => _read(_permission);

  PushPermission _read(String value) => switch (value) {
    'granted' => PushPermission.granted,
    'denied' => PushPermission.denied,
    _ => PushPermission.ask,
  };

  @override
  Future<String?> loadConfig() async {
    // Asks the server each time: a copy kept by the browser may name the
    // gateway or the key from before.
    final response = await _fetch(
      'push.json',
      _FetchOptions(cache: 'no-cache'),
    ).toDart;
    if (!response.ok) {
      if (response.status == 404) return null;
      // An Exception, not an Error: Riverpod asks again only after those.
      throw Exception('push.json: ${response.status}');
    }
    return (await response.text().toDart).toDart;
  }

  @override
  Future<PushPermission> askPermission() async =>
      _read((await _requestPermission().toDart).toDart);

  Future<_Registration> get _registration =>
      _navigator.serviceWorker!.ready.toDart
      // `ready` waits forever for a worker that never started.
      .timeout(const Duration(seconds: 15));

  @override
  Future<PushSubscription> subscribe(String key) =>
      _locked(_subscription, () => _subscribe(key));

  Future<PushSubscription> _subscribe(String key) async {
    final manager = (await _registration).pushManager;
    final bytes = base64Url.decode(base64Url.normalize(key));
    var subscription = await manager.getSubscription().toDart;
    final current = subscription?.options?.applicationServerKey?.toDart;
    // For another key, or it could not be ended when it was to.
    if (subscription != null &&
        (readBrowserValue(_toEnd) != null ||
            current != null && !listEquals(current.asUint8List(), bytes))) {
      await _end(subscription);
      subscription = null;
    }
    if (subscription == null) writeBrowserValue(_toEnd, null);
    subscription ??= await manager
        .subscribe(
          _SubscribeOptions(
            userVisibleOnly: true,
            applicationServerKey: bytes.toJS,
          ),
        )
        .toDart
        // The browser waits for its push service for as long as it takes.
        .timeout(_patience);
    return (
      endpoint: subscription.endpoint,
      p256dh: _keyNamed('p256dh', subscription),
      auth: _keyNamed('auth', subscription),
    );
  }

  String _keyNamed(String name, _Subscription subscription) => base64Url
      .encode(subscription.getKey(name)!.toDart.asUint8List())
      .replaceAll('=', '');

  @override
  Future<String?> currentKey() async {
    final subscription = await (await _registration).pushManager
        .getSubscription()
        .toDart;
    return subscription == null ? null : _keyNamed('p256dh', subscription);
  }

  @override
  Future<void> closeNotifications(
    bool Function(String account, String room, DateTime shown) when,
  ) async {
    try {
      final shown = await (await _registration).getNotifications().toDart;
      for (final notification in shown.toDart) {
        final data = notification.data.dartify();
        if (data is! Map) continue;
        if (when(
          data['account'] as String? ?? '',
          data['room'] as String? ?? '',
          DateTime.fromMillisecondsSinceEpoch((data['at'] as num).toInt()),
        )) {
          notification.close();
        }
      }
    } catch (error) {
      debugPrint('Could not close notifications: $error');
    }
  }

  @override
  Future<bool> setAccount(String account, {required bool on}) async {
    final cache = await _caches?.open(_cacheName).toDart;
    if (cache == null) return false;
    final entry = _accountEntry(account);
    final (had, last) = await _locked(_entries, () async {
      if (on) {
        final had = await cache.match(entry).toDart != null;
        if (!had) await cache.put(entry, _Response('0')).toDart;
        return (had, false);
      }
      final had = (await cache.delete(entry).toDart).toDart;
      final last = had && await _countUnread(cache) == null;
      // At once: the page may close before it is done.
      if (last) writeBrowserValue(_toEnd, 'true');
      return (had, last);
    });
    if (last) {
      unawaited(
        _finishEnding().catchError((Object error) {
          debugPrint('Could not end the push subscription: $error');
          return false;
        }),
      );
    }
    return had;
  }

  @override
  Future<void> unsubscribe() async {
    writeBrowserValue(_toEnd, 'true');
    await _finishEnding();
  }

  @override
  Future<bool> finishEnding() async {
    if (readBrowserValue(_inDoubt) != null) {
      await _locked(_asking, () async {
        if (readBrowserValue(_inDoubt) == null) return;
        writeBrowserValue(_toEnd, 'true');
        writeBrowserValue(_inDoubt, null);
      });
    }
    return _finishEnding();
  }

  Future<bool> _finishEnding() => _locked(_subscription, () async {
    // Another page may have done it.
    if (readBrowserValue(_toEnd) == null) return false;
    final subscription = await (await _registration).pushManager
        .getSubscription()
        .toDart;
    if (subscription == null) {
      writeBrowserValue(_toEnd, null);
      return false;
    }
    await _end(subscription);
    return true;
    // Should another page hold the lock: what waits here is still done then.
  }).timeout(_patience);

  Future<void> _end(_Subscription subscription) async {
    await subscription.unsubscribe().toDart.timeout(_patience);
    writeBrowserValue(_toEnd, null);
    _channel.postMessage(null);
  }

  /// Between the app's pages. A page does not hear itself.
  late final _channel = _Channel(_cacheName);

  @override
  late final Stream<void> ended = () {
    final controller = StreamController<void>.broadcast();
    _channel.addEventListener(
      'message',
      ((JSAny? _) => controller.add(null)).toJS,
    );
    return controller.stream;
  }();

  @override
  Future<bool> maySubscriptionStay(
    String account,
    Future<bool> Function() needless,
  ) =>
      // The lock goes with the page: whoever gets it and finds an account
      // noted knows that nobody is asking any more.
      _locked(_asking, () async {
        _setInDoubt(account, true);
        final stays = await needless();
        if (!stays) writeBrowserValue(_toEnd, 'true');
        _setInDoubt(account, false);
        return stays;
      });

  void _setInDoubt(String account, bool value) {
    final accounts = {...?readBrowserValue(_inDoubt)?.split(' ')};
    value ? accounts.add(account) : accounts.remove(account);
    writeBrowserValue(_inDoubt, accounts.isEmpty ? null : accounts.join(' '));
  }

  @override
  bool isLeftBehind(String account) =>
      readBrowserValue(_leftKey(account)) != null;

  @override
  void setLeftBehind(String account, bool value) =>
      writeBrowserValue(_leftKey(account), value ? 'true' : null);

  @override
  Future<bool> takeExpired(String database) async {
    try {
      final cache = await _caches?.open(_cacheName).toDart;
      if (cache == null) return false;
      return (await cache.delete(_expiredEntry(database)).toDart).toDart;
    } catch (error) {
      debugPrint('Could not read what the session worker left: $error');
      return false;
    }
  }

  @override
  void setBadge(String account, int count) => unawaited(() async {
    try {
      final cache = await _caches?.open(_cacheName).toDart;
      final entry = _accountEntry(account);
      if (cache == null) return;
      await _locked(_entries, () async {
        if (await cache.match(entry).toDart == null) return;
        await cache.put(entry, _Response('$count')).toDart;
        await _countUnread(cache);
      });
    } catch (error) {
      debugPrint('Could not set the badge: $error');
    }
  }());

  /// Puts what the accounts have unread on the app's icon, all together, as
  /// the worker does. Null when none has push on.
  Future<int?> _countUnread(_Cache cache) async {
    int? sum;
    for (final request in (await cache.keys().toDart).toDart) {
      if (!request.url.contains(_accountEntry(''))) continue;
      final entry = await cache.match(request.url).toDart;
      if (entry == null) continue;
      final count = (await entry.text().toDart).toDart;
      sum = (sum ?? 0) + (int.tryParse(count) ?? 0);
    }
    if (_navigator.has('setAppBadge')) {
      final count = sum ?? 0;
      (count > 0 ? _navigator.setAppBadge(count) : _navigator.clearAppBadge())
          .toDart
          .ignore();
    }
    return sum;
  }

  @override
  bool get inFront =>
      _document.visibilityState == 'visible' &&
      (device != PushDevice.other || _document.hasFocus());

  @override
  String openAccount = '';

  bool _noClicks = false;

  @override
  void takesNoClicks() {
    _noClicks = true;
    // Listening is what answers the worker.
    wakes;
  }

  @override
  DateTime get pageBegan =>
      DateTime.fromMillisecondsSinceEpoch(_timeOrigin.toInt());

  @override
  Future<PushClick?> takeClick(
    Future<bool> Function(PushClick click) mine,
  ) async {
    try {
      final cache = await _caches?.open(_cacheName).toDart;
      final entry = await cache?.match(_clicked).toDart;
      if (cache == null || entry == null) return null;
      final text = (await entry.text().toDart).toDart;
      final click = switch (jsonDecode(text)) {
        {
          'account': final String account,
          'room': final String room,
          'at': final num at,
        } =>
          (
            account: account,
            room: room,
            at: DateTime.fromMillisecondsSinceEpoch(at.toInt()),
          ),
        _ => null,
      };
      final late =
          click == null || DateTime.now().difference(click.at) > _clickFor;
      if (!late && !await mine(click)) return null;
      // Two takers at once: only the one that removes it has it.
      if (!(await cache.delete(_clicked).toDart).toDart) return null;
      return late ? null : click;
    } catch (error) {
      debugPrint('Could not read the clicked notification: $error');
    }
    return null;
  }

  @override
  late final Stream<void> wakes = () {
    final controller = StreamController<void>.broadcast();
    _navigator.serviceWorker?.addEventListener(
      'message',
      ((_MessageEvent event) {
        switch (event.data.dartify()) {
          case {'type': 'clicked' || 'shown'}:
            controller.add(null);
          case {'type': 'has'} && final Map<Object?, Object?> request:
            event.ports.toDart.first.postMessage(
              _noClicks
                  ? 'never'.toJS
                  : (request['account'] == openAccount).toJS,
            );
        }
      }).toJS,
    );
    _document.addEventListener(
      'visibilitychange',
      ((JSAny? _) {
        if (_document.visibilityState == 'visible') controller.add(null);
      }).toJS,
    );
    unawaited(_watchPermission(() => controller.add(null)));
    return controller.stream;
  }();

  /// On a computer the permission is changed beside the page, which stays in
  /// view.
  Future<void> _watchPermission(void Function() changed) async {
    try {
      final status = await _navigator.permissions
          ?.query(_PermissionName(name: 'notifications'))
          .toDart;
      status?.addEventListener('change', ((JSAny? _) => changed()).toJS);
    } catch (error) {
      debugPrint('Could not watch the notification permission: $error');
    }
  }
}
