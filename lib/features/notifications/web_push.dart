// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Push notifications in the web build: signing this browser up with the
/// homeserver, so that messages arrive while Hardline is closed.
///
/// The server that serves the app names its push gateway (Sygnal) in
/// `push.json`; without one there is no push, and nothing about it is shown.
/// Turning push on asks for the browser's permission, subscribes to its push
/// service, and sets a pusher on the homeserver that sends to the gateway.
/// `web/push_worker.js` shows what arrives. Setup: docs/push.md.
///
/// The homeserver decides what is pushed, by the account's push rules. It
/// cannot read encrypted messages, so from encrypted rooms it knows neither
/// text nor mentions, keywords or calls.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../../core/matrix/transfers.dart';
import '../../core/platform/browser_push.dart'
    if (dart.library.js_interop) '../../core/platform/browser_push_web.dart';
import '../../bootstrap/matrix_bootstrap.dart';
import '../../core/platform/left_session.dart';
import '../../core/providers/bootstrap_provider.dart';
import '../../core/providers/login_state_provider.dart';
import '../../core/storage/account_values.dart';
import '../../l10n/l10n.dart';
import '../accounts/account_actions.dart';
import '../accounts/account_registry.dart';
import '../accounts/active_client.dart';
import '../accounts/browser_session.dart';
import '../activity/activity_navigation.dart';
import '../auth/login_controller.dart';
import '../home/home_prefs.dart';
import '../people/starting_chats.dart';
import '../phone/phone_shell.dart';
import '../rooms/widgets/room_manage_dialog.dart';
import '../shell/chat_windows.dart';
import '../shell/selection_providers.dart';
import '../shell/window_return.dart';
import '../spaces/space_summary.dart';
import '../voice/call_controller_provider.dart';
import '../voice/call_view_provider.dart';
import '../voice/direct_calls/direct_calls.dart';
import '../voice/livekit_call_controller.dart' show CallStatus;
import 'push_routes.dart';

/// The app id of the pusher, and the name of the gateway's app: the key under
/// `apps` in Sygnal's configuration (docs/push.md).
const kWebPushAppId = 'com.mein1337.hardline.web';

/// Where the Matrix spec has every push gateway listen.
const _gatewayPath = '/_matrix/push/v1/notify';

/// The browser's part, or null on the desktop. Overridden in tests.
final pushBrowserProvider = Provider<PushBrowser?>((_) => browserPush());

/// What `push.json` says: the gateway to send to, and its public key.
@immutable
class PushConfig {
  const PushConfig({required this.gateway, required this.key});

  final Uri gateway;

  /// The gateway's VAPID public key, base64url, as `applicationServerKey`.
  final String key;

  /// Null for anything that does not name a usable gateway: a server without
  /// push answers with empty values, or with a page of its own.
  static PushConfig? parse(String? source) {
    if (source == null) return null;
    try {
      final json = jsonDecode(source);
      if (json is! Map) return null;
      final gateway = json['gateway'];
      final key = json['key'];
      if (gateway is! String || key is! String) return null;
      var uri = Uri.parse(gateway.trim());
      final local = uri.host == 'localhost' || uri.host == '127.0.0.1';
      if (uri.host.isEmpty ||
          !(uri.isScheme('https') || (local && uri.isScheme('http')))) {
        return null;
      }
      if (uri.path.isEmpty || uri.path == '/') {
        uri = uri.replace(path: _gatewayPath);
      }
      // An uncompressed P-256 point: 65 bytes, starting with 4.
      final bytes = base64Url.decode(base64Url.normalize(key.trim()));
      if (bytes.length != 65 || bytes.first != 4) return null;
      return PushConfig(gateway: uri, key: key.trim());
    } on FormatException {
      return null;
    }
  }
}

/// What the server has for push: a gateway, none (no `push.json`, or one that
/// cannot be read), or none any more, said with empty values.
typedef PushServer = ({PushConfig? config, bool givenUp});

@visibleForTesting
PushServer readPushServer(String? source) {
  final config = PushConfig.parse(source);
  var givenUp = false;
  if (config == null && source != null) {
    try {
      givenUp = switch (jsonDecode(source)) {
        {'gateway': '', 'key': ''} => true,
        _ => false,
      };
    } on FormatException {
      // A page of the server's own.
    }
  }
  return (config: config, givenUp: givenUp);
}

final pushConfigProvider = FutureProvider<PushServer>((ref) async {
  final browser = ref.watch(pushBrowserProvider);
  if (browser == null || !(browser.supported || browser.needsHomeScreen)) {
    return (config: null, givenUp: false);
  }
  return readPushServer(await browser.loadConfig());
});

/// Whether to say, at sign-in, that notifications need the Home Screen: on
/// an iPhone or iPad with the page open in a browser, on a server with push.
final pushNeedsHomeScreenProvider = Provider<bool>((ref) {
  final browser = ref.watch(pushBrowserProvider);
  return browser != null &&
      browser.needsHomeScreen &&
      ref.watch(pushConfigProvider).value?.config != null;
});

enum WebPushStatus {
  /// Not on the desktop, not without a gateway, not in a browser that cannot.
  unavailable,
  off,
  on,

  /// The browser or the system refuses, and only its settings change that.
  blocked,
}

@immutable
class WebPushState {
  const WebPushState({
    this.status = WebPushStatus.unavailable,
    this.device = PushDevice.other,
    this.hasGateway = false,
    this.showSender = true,
    this.showText = true,
    this.ask = false,
    this.busy = false,
    this.failed = false,
  });

  final WebPushStatus status;
  final PushDevice device;

  /// Whether the server names a gateway right now. Without, push that is on
  /// can only be turned off.
  final bool hasGateway;

  /// Who wrote and where. Off, the homeserver does not even send it.
  final bool showSender;

  /// The message's text, where the homeserver can read it. Nothing without
  /// [showSender].
  final bool showText;

  /// Whether to offer push in the chat list: never answered so far.
  final bool ask;
  final bool busy;

  /// The last change did not reach the homeserver or the push service.
  final bool failed;

  WebPushState copyWith({
    WebPushStatus? status,
    bool? hasGateway,
    bool? showSender,
    bool? showText,
    bool? ask,
    bool? busy,
    bool? failed,
  }) => WebPushState(
    status: status ?? this.status,
    device: device,
    hasGateway: hasGateway ?? this.hasGateway,
    showSender: showSender ?? this.showSender,
    showText: showText ?? this.showText,
    ask: ask ?? this.ask,
    busy: busy ?? this.busy,
    failed: failed ?? this.failed,
  );
}

/// The account's choice, in its own values (which go when it signs out).
const _choiceKey = 'web_push';

/// One account's push on this browser, as stored: what was chosen, and what
/// the homeserver has. Work that outlives a switch to another account goes on
/// with the one it was begun for.
class _Account {
  _Account(this.active, this._values, this._departures)
    : _user = active.client.userID,
      _departed = _departures[active.storageKey];

  final ActiveClient active;
  final AccountValues _values;
  final String? _user;

  /// [_departuresProvider], and what it said when this began.
  final Map<String, int> _departures;
  final int? _departed;

  /// Null while it was never turned on or off.
  bool? on;

  /// Whether the offer in the chat list was answered.
  bool asked = false;
  bool sender = true;
  bool text = true;

  /// The pushkey of the pusher the homeserver has, or may have.
  String? pushkey;

  /// Those of pushers for earlier subscriptions, which it may have still.
  final replaced = <String>{};

  bool get hasPusher => pushkey != null || replaced.isNotEmpty;

  /// Whether the homeserver may have something else than this says: a pusher
  /// was sent, and no answer came. Sent again once a sync gets through.
  bool unsure = false;

  /// How often that failed in a row, and when to try again.
  int _failures = 0;
  DateTime? _again;

  bool get retryDue => unsure && !(_again?.isAfter(DateTime.now()) ?? false);

  void retryAnew() {
    _failures = 0;
    _again = null;
  }

  /// Whether the person was told that a renewal was given up on.
  bool toldFailed = false;

  void renewed() {
    unsure = false;
    toldFailed = false;
    _failures = 0;
    _again = null;
  }

  /// [again]: whether trying again may help. After the sixth time the next
  /// start does.
  void renewalFailed({required bool again}) {
    unsure = again && ++_failures < 6;
    _again = DateTime.now().add(Duration(seconds: 15 << _failures));
  }

  /// The client alone does not tell: one that was only closed still knows
  /// whose it was, though the account may have been signed out of since.
  bool get signedOut =>
      client.userID == null ||
      client.userID != _user ||
      _departures[key] != _departed;

  Client get client => active.client;
  String get key => active.storageKey;

  Future<void> load() async {
    Object? json;
    try {
      json = jsonDecode(await _values.read(_choiceKey) ?? '');
    } on FormatException {
      return;
    }
    // Someone else signed in where another account's session was ended from
    // elsewhere: theirs is not this one's choice.
    if (json is! Map || json['user'] != client.userID) return;
    on = json['on'] as bool?;
    asked = json['asked'] == true;
    sender = json['sender'] != false;
    text = json['text'] != false;
    pushkey = json['pushkey'] as String?;
    replaced
      ..clear()
      ..addAll([...?json['replaced'] as List?].whereType<String>());
  }

  Future<void> save() async {
    // Signed out meanwhile: nothing of the account is to stay.
    if (signedOut) return;
    await _values.write(
      _choiceKey,
      jsonEncode({
        'user': _user,
        'on': ?on,
        if (asked) 'asked': true,
        'sender': sender,
        'text': text,
        'pushkey': ?pushkey,
        if (replaced.isNotEmpty) 'replaced': [...replaced],
      }),
    );
  }

  /// Takes those of earlier subscriptions back from the homeserver.
  Future<void> removeReplaced() async {
    for (final pushkey in [...replaced]) {
      await client.deletePusher(
        PusherId(appId: kWebPushAppId, pushkey: pushkey),
      );
      replaced.remove(pushkey);
      await save();
    }
  }

  /// Takes the pusher back from the homeserver.
  Future<void> removePusher() async {
    await removeReplaced();
    final pushkey = this.pushkey;
    if (pushkey == null) return;
    await client.deletePusher(PusherId(appId: kWebPushAppId, pushkey: pushkey));
    if (this.pushkey == pushkey) this.pushkey = null;
  }
}

/// What came from the homeserver: the SDK also reports what it changes by
/// itself as a sync, such as a message being sent, without a batch.
Stream<SyncUpdate> _serverSyncs(Client client) =>
    client.onSync.stream.where((sync) => sync.nextBatch.isNotEmpty);

class WebPushController extends Notifier<WebPushState> {
  /// Null while push is unavailable.
  PushConfig? _config;

  /// Whether the server has said that it has no push any more.
  bool _givenUp = false;

  /// The account this was built for. Work begun for an earlier one no longer
  /// touches [state].
  _Account? _account;

  /// When push.json was last read.
  @visibleForTesting
  DateTime configRead = DateTime.now();

  /// The renewal a start does. A change waits for it: the two could
  /// otherwise reach the homeserver in the wrong order.
  Future<void> _renewal = Future.value();

  /// The change in progress, or the last one.
  Future<void> _change = Future.value();

  @override
  WebPushState build() {
    _config = null;
    _givenUp = false;
    _account = null;
    final browser = ref.watch(pushBrowserProvider);
    if (browser == null || !browser.supported) return const WebPushState();
    final active = ref.watch(activeClientProvider);
    if (!ref.watch(isLoggedInProvider)) return const WebPushState();
    final account = _account = _Account(
      active,
      ref.watch(accountValuesProvider),
      ref.read(_departuresProvider),
    );
    final wakes = browser.wakes.listen((_) => _recheck());
    final syncs = _serverSyncs(active.client).listen((_) {
      final config = ref.read(pushConfigProvider);
      if (!account.retryDue ||
          account.on != true ||
          state.busy ||
          _gone(account) ||
          state.status != WebPushStatus.on ||
          // The answer may name another key.
          config.isLoading && !config.hasError) {
        return;
      }
      // Once: the syncs go on while this is on its way.
      account.unsure = false;
      unawaited(_settle(browser, account));
    });
    // Another page signed out of an account its homeserver was not reached
    // for (`abandonPush`), or found a new key in push.json: this one needs a
    // new subscription, for the key as it is now.
    final ends = browser.ended.listen((_) {
      account
        ..retryAnew()
        // Should push.json not be had: with a sync, by what is known.
        ..unsure = true;
      ref.invalidate(pushConfigProvider);
    });
    ref.onDispose(() {
      unawaited(wakes.cancel());
      unawaited(syncs.cancel());
      unawaited(ends.cancel());
    });
    // Asked again by itself while the server does not answer.
    var started = false;
    ref.listen(pushConfigProvider, (_, answer) {
      // Not the answer from before, while asking again.
      if (answer case AsyncData(:final value, isLoading: false)) {
        started = true;
        configRead = DateTime.now();
        unawaited(_start(browser, account, value));
      } else if (answer.hasError && !started) {
        started = true;
        unawaited(_start(browser, account, (config: null, givenUp: false)));
      }
    }, fireImmediately: true);
    return WebPushState(device: browser.device);
  }

  /// Whether [account] is no longer the one on screen.
  bool _gone(_Account account) => !ref.mounted || !identical(_account, account);

  Future<void> _start(
    PushBrowser browser,
    _Account account,
    PushServer server,
  ) async {
    await account.load();
    if (_gone(account)) return;
    // Logged out as Hardline closes: nothing is to arrive after that.
    if (account.on == true && !ref.read(staysLoggedInProvider)(account.key)) {
      account.on = false;
      await account.save();
    }
    if (_gone(account)) return;
    final config = server.config;
    // Not having it says nothing new.
    _givenUp = server.givenUp || config == null && _givenUp;
    if (config == null) {
      // Given up for good, not just missing for a while: nothing is to reach
      // the old gateway. The choice stays, should there be one again.
      if (server.givenUp && account.hasPusher) {
        await _withdraw(browser, account);
      }
      if (server.givenUp && !_gone(account)) {
        _config = null;
        state = WebPushState(device: browser.device);
      }
      if (server.givenUp || _gone(account) || _config != null) return;
      // The homeserver goes on sending to the gateway it knows, so push that
      // is on is still there, to be tidied up after and turned off.
      if (!state.busy) {
        state = state.copyWith(
          status: _shownFor(browser, account),
          showSender: account.sender,
          showText: account.text,
        );
      }
      if (account.hasPusher) await _settle(browser, account);
      return;
    }
    if (_gone(account)) return;
    _config = config;
    // A change by hand sets it itself, once it knows how it went.
    state = state.copyWith(
      status: state.busy ? null : _statusFor(browser, account),
      hasGateway: true,
      showSender: account.sender,
      showText: account.text,
      ask: !state.busy && account.on == null && !account.asked,
    );
    // Every start: the browser may have replaced the subscription, the
    // homeserver may have dropped the pusher, and the language or the
    // gateway may be another. Should it fail, the pusher from before most
    // likely still works, so push stays on.
    await _settle(browser, account);
  }

  /// Brings the homeserver to what [account] says, after whatever it is being
  /// told already.
  Future<void> _settle(PushBrowser browser, _Account account) =>
      _renewal = _renewal.then((_) async {
        if (_gone(account)) return;
        // A change by hand is waiting for this one, and does it itself.
        if (state.busy) {
          account.unsure = true;
          return;
        }
        switch (_statusFor(browser, account)) {
          case WebPushStatus.on when _config == null:
            // Nothing to renew it with.
            break;
          case WebPushStatus.on:
            await _renew(browser, account);
          case WebPushStatus.off when account.on == true:
            // Not allowed yet, and not refused either.
            break;
          default:
            // Left behind: it could not be taken back before. Or blocked:
            // nothing could be shown, so nothing is to be sent; it stays
            // chosen, and comes back once the person allows it again.
            if (account.hasPusher) return _withdraw(browser, account);
            // The page closed before the browser heard of it.
            try {
              await browser.setAccount(account.key, on: false);
            } catch (error) {
              debugPrint('Could not end push in the browser: $error');
            }
        }
      });

  Future<void> _renew(PushBrowser browser, _Account account) async {
    try {
      await _register(browser, account);
      if (account.toldFailed && !_gone(account)) {
        state = state.copyWith(failed: false);
      }
      account.renewed();
    } catch (error) {
      debugPrint('Could not renew push notifications: $error');
      // A real refusal would be the same again.
      account.renewalFailed(
        again: error is! MatrixException || !_refusals.contains(error.error),
      );
      // The pusher from before may be for a subscription that is gone.
      if (!account.unsure && !_gone(account)) {
        account.toldFailed = true;
        state = state.copyWith(failed: true);
      }
    }
  }

  static const _refusals = {
    MatrixError.M_FORBIDDEN,
    MatrixError.M_MISSING_PARAM,
    MatrixError.M_INVALID_PARAM,
    MatrixError.M_BAD_JSON,
    MatrixError.M_UNRECOGNIZED,
  };

  /// Ends push for [account] in the browser and at the homeserver. The first
  /// is enough for nothing of it to be shown any more; a homeserver that
  /// cannot be reached is asked again at the next start.
  Future<void> _withdraw(PushBrowser browser, _Account account) async {
    try {
      await browser.setAccount(account.key, on: false);
      await browser.closeNotifications((key, _, _) => key == account.key);
    } catch (error) {
      debugPrint('Could not end push in the browser: $error');
    }
    // Before asking: the page may close before the answer is here.
    if (account.hasPusher) browser.setLeftBehind(account.key, true);
    try {
      await account.removePusher();
      browser.setLeftBehind(account.key, false);
    } catch (error) {
      debugPrint('Could not take back the pusher: $error');
    }
    await account.save();
  }

  /// The subscription ended. Not a rebuild: a change by hand may be waiting
  /// for the person.
  void resubscribe() {
    if (!ref.mounted) return;
    final browser = ref.read(pushBrowserProvider);
    final account = _account;
    if (browser == null || account == null || account.signedOut) return;
    account.retryAnew();
    // A change on its way may have used the old one: again with a sync.
    account.unsure = true;
    unawaited(_settle(browser, account));
  }

  WebPushStatus get _off =>
      _config == null ? WebPushStatus.unavailable : WebPushStatus.off;

  /// Without a gateway there is only push that is on already.
  WebPushStatus _shownFor(PushBrowser browser, _Account account) =>
      switch (_statusFor(browser, account)) {
        final status
            when _config != null || status == WebPushStatus.on && !_givenUp =>
          status,
        _ => WebPushStatus.unavailable,
      };

  WebPushStatus _statusFor(PushBrowser browser, _Account account) =>
      switch (browser.permission) {
        PushPermission.denied => WebPushStatus.blocked,
        PushPermission.granted when account.on == true => WebPushStatus.on,
        _ => WebPushStatus.off,
      };

  /// The permission may have been changed in the system's settings while the
  /// page was away.
  void _recheck() {
    final browser = ref.read(pushBrowserProvider);
    final account = _account;
    if (browser == null || account == null || state.busy) return;
    if (ref.read(pushConfigProvider).hasError) {
      // What was known before goes on meanwhile.
      ref.invalidate(pushConfigProvider);
    }
    // The gateway or its key may be new, and the homeserver may have dropped
    // the pusher: a web app can stay open for weeks.
    else if (DateTime.now().difference(configRead) > const Duration(hours: 1)) {
      return ref.invalidate(pushConfigProvider);
    }
    // What the homeserver was not reached for then.
    if (_givenUp && account.hasPusher) {
      unawaited(_start(browser, account, (config: null, givenUp: true)));
      return;
    }
    if (_shownFor(browser, account) == state.status) {
      if (state.status == WebPushStatus.on) {
        unawaited(_checkSubscription(browser, account));
      }
      return;
    }
    unawaited(_start(browser, account, (config: _config, givenUp: false)));
  }

  /// Renews push if the browser has dropped or replaced the subscription, as
  /// some do now and then, while the page stayed open.
  Future<void> _checkSubscription(PushBrowser browser, _Account account) async {
    try {
      if (await browser.currentKey() == account.pushkey) return;
    } catch (error) {
      debugPrint('Could not check the push subscription: $error');
      return;
    }
    if (_gone(account) || state.busy || state.status != WebPushStatus.on) {
      return;
    }
    await _settle(browser, account);
  }

  /// Turns push on. Must be called straight from a tap, with nothing awaited
  /// before it: iOS asks for the permission only then.
  ///
  /// The account must stay logged in (`browser_session.dart`): one that does
  /// not is signed out as Hardline closes, and its pusher goes with it.
  /// [onFailed] takes back what was changed for that. Not called once another
  /// account is open: this one was left as one that stays.
  Future<void> turnOn({VoidCallback? onFailed}) => _change = _turnOn(onFailed);

  Future<void> _turnOn(VoidCallback? onFailed) async {
    final browser = ref.read(pushBrowserProvider);
    final account = _account;
    if (browser == null || account == null || _config == null || state.busy) {
      onFailed?.call();
      return;
    }
    final asked = browser.askPermission();
    state = state.copyWith(busy: true, failed: false);
    try {
      final permission = await asked;
      if (_gone(account)) return;
      if (permission != PushPermission.granted) {
        onFailed?.call();
        state = state.copyWith(
          busy: false,
          status: _statusFor(browser, account),
        );
        return;
      }
      await _renewal;
      if (_gone(account)) return;
      await _register(browser, account);
      account
        ..on = true
        ..asked = true;
      await account.save();
      if (_gone(account)) return;
      state = state.copyWith(busy: false, status: WebPushStatus.on, ask: false);
    } catch (error) {
      // It may still have been on, with the permission taken back meanwhile.
      if (account.on == true) account.on = false;
      // The homeserver may have the pusher all the same.
      await _withdraw(browser, account);
      if (!_gone(account)) onFailed?.call();
      _fail(error, account);
    }
  }

  /// The browser did not keep the choice to stay logged in, without which
  /// push is not turned on.
  void couldNotStay() => state = state.copyWith(failed: true);

  /// Off only once the homeserver has taken the pusher back: with another
  /// account still on here, its pushes would go on arriving.
  Future<void> turnOff() => _change = _turnOff();

  Future<void> _turnOff() async {
    final browser = ref.read(pushBrowserProvider);
    final account = _account;
    if (browser == null ||
        account == null ||
        state.busy ||
        state.status != WebPushStatus.on) {
      return;
    }
    state = state.copyWith(busy: true, failed: false);
    // Before anything else: the page may close before the rest is done, which
    // the next start then does.
    account.on = false;
    await account.save();
    try {
      await _renewal;
      await account.removePusher();
    } catch (error) {
      // Nobody would hear of it: off all the same, as in [stop].
      if (_gone(account)) return _withdraw(browser, account);
      account
        ..on = true
        // It may be gone all the same: put back with the next sync.
        ..unsure = true;
      await account.save();
      return _fail(error, account);
    }
    await _withdraw(browser, account);
    if (_gone(account)) return;
    state = state.copyWith(busy: false, status: _off);
  }

  /// Off in any case, for an account that is to be logged out as Hardline
  /// closes: what the homeserver may still send is shown without its content,
  /// and the next start takes the pusher back.
  Future<void> stop() async {
    final browser = ref.read(pushBrowserProvider);
    final account = _account;
    if (browser == null || account == null) return;
    // At once: the page may close while the rest is still waiting.
    final wasOn = account.on == true;
    if (wasOn) {
      account.on = false;
      await account.save();
    }
    await _change;
    await _renewal;
    // Not read yet while the server has not said whether it has push.
    if (account.on == null) await account.load();
    if (!wasOn && account.on != true) return;
    account
      ..on = false
      ..unsure = false;
    if (!_gone(account)) state = state.copyWith(busy: true, failed: false);
    await account.save();
    await _withdraw(browser, account);
    if (_gone(account)) return;
    state = state.copyWith(
      busy: false,
      status: state.status == WebPushStatus.on ? _off : null,
    );
  }

  Future<void> setShowSender(bool value) =>
      _change = _show(sender: value, text: state.showText);

  Future<void> setShowText(bool value) =>
      _change = _show(sender: state.showSender, text: value);

  Future<void> _show({required bool sender, required bool text}) async {
    final browser = ref.read(pushBrowserProvider);
    final account = _account;
    final config = _config;
    if (browser == null ||
        account == null ||
        config == null ||
        state.busy ||
        state.status != WebPushStatus.on) {
      return;
    }
    state = state.copyWith(
      showSender: sender,
      showText: text,
      busy: true,
      failed: false,
    );
    final before = (account.sender, account.text);
    // Before anything else, as in [_turnOff].
    account
      ..sender = sender
      ..text = text;
    await account.save();
    try {
      await _renewal;
      // Also once another account is open: until this one is again, its
      // homeserver would go on sending what is not to be shown.
      await _register(browser, account, leftWith: config);
      if (_gone(account)) return;
      state = state.copyWith(busy: false, showSender: sender, showText: text);
    } catch (error) {
      if (_gone(account)) return;
      account
        ..sender = before.$1
        ..text = before.$2;
      account.unsure = true;
      await account.save();
      state = state.copyWith(
        showSender: account.sender,
        showText: account.text,
      );
      _fail(error, account);
    }
  }

  /// "No thanks" in the chat list: not offered there again.
  Future<void> dismissAsk() async {
    state = state.copyWith(ask: false);
    final account = _account;
    if (account == null) return;
    account.asked = true;
    await account.save();
  }

  void _fail(Object error, _Account account) {
    debugPrint('Could not change push notifications: $error');
    if (_gone(account)) return;
    state = state.copyWith(busy: false, failed: true);
  }

  /// Subscribes with the browser's push service, and tells the homeserver.
  /// Only while [account] is on screen, unless [leftWith] says what to go by
  /// afterwards; never once it is signed out.
  Future<void> _register(
    PushBrowser browser,
    _Account account, {
    PushConfig? leftWith,
  }) async {
    final config = leftWith ?? _config!;
    // The last account here under this key ran out rather than signed out: its
    // homeserver goes on sending under a name that would be this one's.
    if (!account.hasPusher && browser.isLeftBehind(account.key)) {
      await browser.unsubscribe();
    }
    final previous = account.pushkey;
    final subscription = await browser.subscribe(config.key);
    if (_gone(account) && (leftWith == null || account.signedOut)) {
      throw StateError('another account is open');
    }
    // Known before the homeserver has it: should its answer get lost, the
    // pusher can still be taken back.
    account.pushkey = subscription.p256dh;
    if (previous != null) account.replaced.add(previous);
    account.replaced.remove(subscription.p256dh);
    await account.save();
    await browser.setAccount(account.key, on: true);
    // Meanwhile: what was noted has been cleared away already.
    if (account.signedOut) {
      await browser.setAccount(account.key, on: false);
      throw StateError('signed out');
    }
    browser.setLeftBehind(account.key, false);
    ref.read(_endedProvider).remove(account.key);
    await account.client.postPusher(
      pusherFor(
        config: config,
        subscription: subscription,
        account: account.key,
        showSender: account.sender,
        showText: account.text,
      ),
      // One browser has one subscription for all its accounts; without this
      // the homeserver drops the other accounts' pushers.
      append: true,
    );
    // Should it fail, the next renewal tries again.
    account.removeReplaced().ignore();
  }
}

final webPushProvider = NotifierProvider<WebPushController, WebPushState>(
  WebPushController.new,
);

/// The pusher that makes the homeserver send this account's notifications
/// to this browser.
@visibleForTesting
Pusher pusherFor({
  required PushConfig config,
  required PushSubscription subscription,
  required String account,
  required bool showSender,
  required bool showText,
}) => Pusher(
  appId: kWebPushAppId,
  pushkey: subscription.p256dh,
  appDisplayName: 'Hardline',
  deviceDisplayName: deviceDisplayName(),
  kind: 'http',
  lang: l10n.localeName,
  data: PusherData(
    url: config.gateway,
    // Only the ids of room and event: neither the gateway nor anything after
    // it learns who wrote.
    format: showSender ? null : 'event_id_only',
    additionalProperties: {
      'endpoint': subscription.endpoint,
      'auth': subscription.auth,
      // No push for a changed unread count alone: it would show nothing, and
      // iOS takes the permission from a site that does that.
      'events_only': true,
      // Comes with every push, for web/push_worker.js.
      'default_payload': {
        'hardline': {
          'account': account,
          'who': showSender,
          'text': showSender && showText,
          'words': {
            'message': l10n.newMessage,
            'call': l10n.voiceCall,
            'invited': l10n.inviterInvited('{name}'),
          },
        },
      },
    },
  ),
);

/// Forgets the accounts that leave this browser, however they do: what they
/// have on the lock screen goes, and nothing they still send is shown, even
/// when their homeserver was not reached to end the session. Kept alive by
/// the app itself, since the shell goes with the last account.
final pushAccountsProvider = Provider<void>((ref) {
  final browser = ref.watch(pushBrowserProvider);
  if (browser == null || !browser.supported) return;
  unawaited(() async {
    try {
      // Only other pages hear of it by themselves, and this one may have
      // told its homeserver of the subscription already.
      if (await browser.finishEnding() && ref.mounted) {
        ref.read(webPushProvider.notifier).resubscribe();
      }
    } catch (error) {
      debugPrint('Could not end the push subscription: $error');
    }
  }());
  ref.listen(accountRegistryProvider, (previous, next) {
    if (previous == null) return;
    for (final entry in previous.entries) {
      if (next.byKey(entry.storageKey) != null) continue;
      unawaited(_forget(ref, browser, entry.storageKey));
    }
  });
  // Or stay in the list, their session ended from elsewhere.
  ref.listen(loginStateProvider, (previous, next) {
    if (next.value != LoginState.loggedOut ||
        (previous?.value ?? LoginState.loggedOut) == LoginState.loggedOut) {
      return;
    }
    final key = ref.read(activeClientProvider).storageKey;
    // Not by the person here, and more than a token that ran out.
    if (previous?.value == LoginState.loggedIn &&
        !ref.read(accountActionsProvider).busy) {
      pushSessionEnded(ref.container, key);
    }
    unawaited(_forget(ref, browser, key));
  });
});

/// The accounts whose session is known to be over, and its pushers with it.
final _endedProvider = Provider<Set<String>>((_) => {});

/// How often an account has left this browser under each storage key.
final _departuresProvider = Provider<Map<String, int>>((_) => {});

void _depart(ProviderContainer container, String storageKey) => container
    .read(_departuresProvider)
    .update(storageKey, (count) => count + 1, ifAbsent: () => 1);

Future<void> _forget(Ref ref, PushBrowser browser, String storageKey) async {
  final ended = ref.read(_endedProvider);
  await browser.closeNotifications((account, _, _) => account == storageKey);
  var had = true;
  try {
    had = await browser.setAccount(storageKey, on: false);
  } catch (error) {
    debugPrint('Could not end push for a signed-out account: $error');
  }
  // Until its session is over, which may take a later start.
  if (had && !ended.contains(storageKey)) {
    browser.setLeftBehind(storageKey, true);
  }
}

/// For an account whose session has ended: the homeserver has dropped its
/// pushers.
void pushSessionEnded(ProviderContainer container, String storageKey) {
  _depart(container, storageKey);
  container.read(_endedProvider).add(storageKey);
  container.read(pushBrowserProvider)?.setLeftBehind(storageKey, false);
}

/// For an account the session worker has ended after its tab closed, and
/// whose [database] it deleted. [expired] when its token had only run out.
Future<void> pushSessionCleared(
  ProviderContainer container,
  String storageKey,
  String database, {
  bool expired = false,
}) async {
  final browser = container.read(pushBrowserProvider);
  final noted = await browser?.takeExpired(database) ?? false;
  if (expired || noted) return abandonPush(container, storageKey);
  pushSessionEnded(container, storageKey);
}

/// Enough of a session to ask its homeserver about it.
typedef PushSession = ({http.Client http, Uri homeserver, String token});

PushSession? pushSessionOf(Client client) =>
    switch ((client.homeserver, client.accessToken)) {
      (final homeserver?, final token?) => (
        http: client.httpClient,
        homeserver: homeserver,
        token: token,
      ),
      _ => null,
    };

/// Whether the homeserver says that [session] is no more, rather than that
/// only its token ran out.
Future<bool> _isOver(PushSession session) async {
  try {
    final response = await session.http
        .get(
          matrixUrl(session.homeserver, 'account/whoami'),
          headers: {'Authorization': 'Bearer ${session.token}'},
        )
        .timeout(const Duration(seconds: 8));
    return response.statusCode == 401 && !isSoftLogout(response.body);
  } catch (error) {
    debugPrint('Could not ask about a signed-out session: $error');
    return false;
  }
}

/// For an account that leaves without its homeserver having been reached: its
/// session goes on there, with nothing left here to end it, and so would its
/// pushes, as "New message" for nobody. So the subscription they are sent to
/// ends. The accounts on screen, here and in other tabs, get a new one at
/// once; any other one with push on, when it is next opened.
///
/// [error] is why the session could not be ended, and [session] what it was
/// when that was begun.
Future<void> abandonPush(
  ProviderContainer container,
  String storageKey, [
  Object? error,
  PushSession? session,
]) async {
  final browser = container.read(pushBrowserProvider);
  final controller = container.read(webPushProvider.notifier);
  if (browser == null || !browser.supported) return;
  _depart(container, storageKey);
  // Over already, and its pushers with it. Not when only the token ran out.
  if (error is MatrixException &&
      error.error == MatrixError.M_UNKNOWN_TOKEN &&
      error.raw['soft_logout'] != true) {
    return pushSessionEnded(container, storageKey);
  }
  try {
    final had = await browser.setAccount(storageKey, on: false);
    final left = browser.isLeftBehind(storageKey);
    // Its pushes end below, or with a later try.
    browser.setLeftBehind(storageKey, false);
    if (!had && !left) return;
  } catch (error) {
    debugPrint('Could not end push for a signed-out account: $error');
  }
  // Not waited for: what is left of the account goes first, and the push
  // service may take long. Should it fail, the next start tries again.
  unawaited(() async {
    // Not a request that failed: the client had been cleared before there
    // was one, most likely since the session was ended from elsewhere.
    try {
      if (error is Error &&
          session != null &&
          await browser.maySubscriptionStay(
            storageKey,
            () => _isOver(session),
          )) {
        // Nothing else to do: another account may be signed in under the
        // same key by now.
        return;
      }
      await browser.unsubscribe();
    } catch (error) {
      debugPrint('Could not end the push subscription: $error');
    }
    controller.resubscribe();
  }());
}

/// Whether an account outlives its tab. A provider so tests can answer.
final staysLoggedInProvider = Provider<bool Function(String storageKey)>(
  (_) => staysLoggedIn,
);

/// Asks before a click switches away from [active] at a price: an account
/// that does not stay is logged out by that, and a call or an upload ends.
Future<bool> _maySwitch(
  ProviderContainer container,
  ActiveClient active,
) async {
  final call = container.read(callControllerProvider).status;
  final prices = [
    if (container.read(isLoggedInProvider) &&
        !container.read(staysLoggedInProvider)(active.storageKey))
      l10n.pushSwitchEndsSession(active.client.userID ?? ''),
    if (call == CallStatus.connected ||
        call == CallStatus.joining ||
        container.read(directCallsProvider).call != null)
      l10n.pushSwitchLeavesCall,
    if (Transfers.instance.isUploading) l10n.pushSwitchStopsUpload,
  ];
  if (prices.isEmpty) return true;
  final context = container.read(pushRoutesProvider).navigator?.context;
  if (context == null) return false;
  return confirmRoomChange(
    context,
    title: l10n.pushSwitchTitle,
    body: prices.join('\n'),
    action: l10n.switchLabel,
  );
}

/// Opens the room of a clicked notification, takes back the notifications of
/// rooms that have been read, and keeps the number on the app's icon.
/// Kept alive by the app itself: a click may find the sign-in page.
final webPushDriverProvider = Provider<void>((ref) {
  final browser = ref.watch(pushBrowserProvider);
  if (browser == null || !browser.supported) return;
  final active = ref.watch(activeClientProvider);
  final client = active.client;
  browser.openAccount = active.storageKey;
  ref.onDispose(() => browser.openAccount = '');

  // What the person has in front.
  (String?, PhoneTab) place() =>
      (ref.read(selectedRoomIdProvider), ref.read(phoneTabProvider));
  // A direct chat being made counts as the room it turns into. Not by [ref],
  // which an account switch takes away.
  final container = ref.container;
  bool samePlace((String?, PhoneTab) before, (String?, PhoneTab) now) =>
      now.$2 == before.$2 &&
      container.read(startingChatsProvider.notifier).isSame(before.$1, now.$1);

  // The click that waits for something unsaved, and where that was.
  ({DateTime at, (String?, PhoneTab) place})? held;

  Future<void> openClicked() async {
    var late = false;
    final click = await browser.takeClick((click) async {
      final account = click.account;
      // The start comes first, which a switch would pull the client from
      // under, and an account being added or switched. Each asks for the
      // click again.
      if (!ref.mounted ||
          !ref.read(bootstrapProvider).hasValue ||
          ref.read(loginControllerProvider).busy ||
          ref.read(accountActionsProvider).busy) {
        return false;
      }
      final waited = held;
      held = null;
      // The person has gone somewhere else meanwhile.
      if (waited != null &&
          waited.at == click.at &&
          !samePlace(waited.place, place())) {
        return late = true;
      }
      if (ref
          .read(pushRoutesProvider)
          .mustStay(switching: account != active.storageKey)) {
        held = (at: click.at, place: place());
        return false;
      }
      // Open in another tab: only that one can show the chat.
      if (account == active.storageKey) return true;
      if (await accountLocks.isOpenElsewhere(account)) return false;
      // The list is as this tab last saw it; another may have added the
      // account since, or removed it.
      final accounts = ref.read(accountRegistryProvider.notifier);
      await accounts.reload();
      if (!ref.mounted) return false;
      if (ref.read(accountRegistryProvider).byKey(account) == null ||
          !canSwitchTo(account)) {
        late = true;
      }
      return true;
    });
    if (click == null || late || !ref.mounted) return;
    if (click.account != active.storageKey &&
        !await _maySwitch(container, active)) {
      return;
    }
    // Settings and the like lie over the chats, and read providers that an
    // account switch takes away.
    container.read(pushRoutesProvider).backToChats();
    if (click.account != active.storageKey) {
      await container
          .read(accountActionsProvider.notifier)
          .switchTo(click.account);
    }
    final opened = container.read(activeClientProvider);
    if (opened.storageKey != click.account) return;
    await opened.client.roomsLoading;
    if (opened.client.getRoomById(click.room) == null) {
      // The push was faster than the sync.
      (String?, PhoneTab) placeNow() => (
        container.read(selectedRoomIdProvider),
        container.read(phoneTabProvider),
      );
      final before = placeNow();
      try {
        await opened.client.onSync.stream
            .firstWhere((_) => opened.client.getRoomById(click.room) != null)
            .timeout(const Duration(seconds: 10));
      } catch (_) {}
      // The person has gone somewhere else meanwhile, or begun something.
      if (!samePlace(before, placeNow()) ||
          container.read(pushRoutesProvider).mustStay(switching: false)) {
        return;
      }
    }
    if (container.read(activeClientProvider) != opened) return;
    final room = opened.client.getRoomById(click.room);
    if (room == null || room.membership == Membership.invite) {
      // Nothing to read yet: the list, where the invite can be answered.
      container.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      container.read(selectedRoomIdsProvider.notifier).clear(kHomeSpaceId);
      container
          .read(phoneTabProvider.notifier)
          .show(
            container.read(homeLayoutProvider).hidden.contains(HomeCard.invites)
                ? PhoneTab.chats
                : PhoneTab.home,
          );
      return;
    }
    if (container.read(callControllerProvider).isInCallFor(click.room)) {
      container.read(timelinePreferredProvider.notifier).showTimeline();
    }
    openRoomIn(container, click.room);
    container.read(windowReturnProvider).write(click.room);
  }

  /// The rooms whose messages are in view: no page lies over the chats, nor
  /// the call over the chat of its room.
  Set<String> inView() {
    if (!browser.inFront || ref.read(pushRoutesProvider).coversChats) {
      return const {};
    }
    final call = ref.read(callControllerProvider);
    final timeline = ref.read(timelinePreferredProvider);
    return {
      for (final room in ref.read(roomsInFrontProvider))
        if (timeline || !call.isInCallFor(room)) room,
    };
  }

  void closeInFront() {
    final inFront = inView();
    if (inFront.isEmpty) return;
    unawaited(
      browser.closeNotifications(
        (account, room, _) =>
            account == active.storageKey && inFront.contains(room),
      ),
    );
  }

  // Only after a sync: until then a page that starts or comes back does not
  // know yet what arrived while it was away.
  var asked = browser.pageBegan;
  Future<void> tidy() async {
    // What the homeserver says is from after this sync was asked for, which
    // is as soon as the one before was here. A page that was frozen meanwhile
    // gets to see an old answer, with newer notifications beside it.
    final since = asked;
    asked = DateTime.now();
    if (ref.read(webPushProvider).status != WebPushStatus.on) return;
    closeInFront();
    final unread = {
      for (final room in client.rooms)
        if (room.notificationCount > 0 || room.membership == Membership.invite)
          room.id,
    };
    final inFront = inView();
    final waiting = <String>{};
    await browser.closeNotifications((account, room, shown) {
      // One without an account only said that something had arrived.
      if (account != active.storageKey && account.isNotEmpty) return false;
      if (unread.contains(room)) return false;
      if (shown.isBefore(since)) return true;
      if (account.isNotEmpty && !inFront.contains(room)) waiting.add(room);
      return false;
    });
    // As Synapse counts: rooms, not messages. Each time, since the worker
    // sets it as well.
    browser.setBadge(active.storageKey, unread.length + waiting.length);
  }

  ref.listen(webPushProvider, (previous, next) {
    if (previous?.status == next.status) return;
    // Unavailable is also what it is while an account is being opened.
    if (next.status == WebPushStatus.on ||
        next.status == WebPushStatus.unavailable) {
      return;
    }
    if (previous?.status == WebPushStatus.on) {
      unawaited(
        browser.closeNotifications(
          (account, _, _) => account == active.storageKey,
        ),
      );
    }
  });
  ref.listen(timelinePreferredProvider, (_, _) => closeInFront());
  // What kept a click waiting may be over.
  final routes = ref.watch(pushRoutesProvider);
  void retry() => scheduleMicrotask(() {
    if (!ref.mounted) return;
    closeInFront();
    unawaited(openClicked());
  });
  routes.addListener(retry);
  ref.onDispose(() => routes.removeListener(retry));
  ref.listen(bootstrapProvider.select((state) => state.hasValue), (_, ready) {
    if (ready) retry();
  });
  ref.listen(accountActionsProvider.select((state) => state.busy), (_, busy) {
    if (!busy) retry();
  });
  ref.listen(loginControllerProvider.select((state) => state.busy), (_, busy) {
    if (!busy) retry();
  });
  unawaited(openClicked());
  final syncs = _serverSyncs(client).listen((_) {
    unawaited(tidy());
    // What is sent, say, comes back with a sync.
    if (held != null) unawaited(openClicked());
  });
  final wakes = browser.wakes.listen((_) {
    closeInFront();
    unawaited(openClicked());
  });
  ref.onDispose(() {
    unawaited(syncs.cancel());
    unawaited(wakes.cancel());
  });
});
