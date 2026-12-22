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
import 'package:matrix/matrix.dart';

import '../../core/platform/browser_push.dart'
    if (dart.library.js_interop) '../../core/platform/browser_push_web.dart';
import '../../bootstrap/matrix_bootstrap.dart';
import '../../core/providers/login_state_provider.dart';
import '../../core/storage/account_values.dart';
import '../../l10n/l10n.dart';
import '../accounts/account_actions.dart';
import '../accounts/account_registry.dart';
import '../accounts/active_client.dart';
import '../accounts/browser_session.dart';
import '../activity/activity_navigation.dart';
import '../auth/login_controller.dart';
import '../phone/phone_shell.dart';
import '../rooms/widgets/room_manage_dialog.dart';
import '../shell/chat_windows.dart';
import '../shell/selection_providers.dart';
import '../spaces/space_summary.dart';
import '../voice/call_controller_provider.dart';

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

final pushConfigProvider = FutureProvider<PushConfig?>((ref) async {
  final browser = ref.watch(pushBrowserProvider);
  if (browser == null || !(browser.supported || browser.needsHomeScreen)) {
    return null;
  }
  return PushConfig.parse(await browser.loadConfig());
});

/// Whether to say, at sign-in, that notifications need the Home Screen: on
/// an iPhone or iPad with the page open in a browser, on a server with push.
final pushNeedsHomeScreenProvider = Provider<bool>((ref) {
  final browser = ref.watch(pushBrowserProvider);
  return browser != null &&
      browser.needsHomeScreen &&
      ref.watch(pushConfigProvider).value != null;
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
    this.showSender = true,
    this.showText = true,
    this.ask = false,
    this.busy = false,
    this.failed = false,
  });

  final WebPushStatus status;
  final PushDevice device;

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
    bool? showSender,
    bool? showText,
    bool? ask,
    bool? busy,
    bool? failed,
  }) => WebPushState(
    status: status ?? this.status,
    device: device,
    showSender: showSender ?? this.showSender,
    showText: showText ?? this.showText,
    ask: ask ?? this.ask,
    busy: busy ?? this.busy,
    failed: failed ?? this.failed,
  );
}

/// The account's choice, in its own values (which go when it signs out).
const _choiceKey = 'web_push';

class WebPushController extends Notifier<WebPushState> {
  /// Null while push is unavailable.
  PushConfig? _config;

  /// The pushkey of the pusher the homeserver has for this account here.
  String? _pushkey;

  /// The renewal a start does. A change waits for it: the two could
  /// otherwise reach the homeserver in the wrong order.
  Future<void> _renewal = Future.value();

  /// The change in progress, or the last one.
  Future<void> _change = Future.value();

  /// Whether the homeserver may have something else than this says: a pusher
  /// was sent, and no answer came. Sent again once a sync gets through.
  bool _unsure = false;

  /// Counts the accounts this was built for: work begun for an earlier one
  /// stops where it is.
  int _generation = 0;

  @override
  WebPushState build() {
    final generation = ++_generation;
    _config = null;
    _pushkey = null;
    _unsure = false;
    final browser = ref.watch(pushBrowserProvider);
    if (browser == null || !browser.supported) return const WebPushState();
    final client = ref.watch(activeClientProvider).client;
    if (!ref.watch(isLoggedInProvider)) return const WebPushState();
    final wakes = browser.wakes.listen((_) => _recheck());
    final syncs = client.onSync.stream.listen((_) {
      if (!_unsure || state.busy || state.status != WebPushStatus.on) return;
      _unsure = false;
      _renewal = _renew(browser, generation);
    });
    ref.onDispose(() {
      unawaited(wakes.cancel());
      unawaited(syncs.cancel());
    });
    // Asked again by itself while the server does not answer.
    ref.listen(pushConfigProvider, (_, config) {
      if (config case AsyncData(:final value)) {
        unawaited(_start(browser, generation, value));
      }
    }, fireImmediately: true);
    return WebPushState(device: browser.device);
  }

  bool _stale(int generation) => !ref.mounted || generation != _generation;

  AccountValues get _values => ref.read(accountValuesProvider);

  Future<void> _start(
    PushBrowser browser,
    int generation,
    PushConfig? config,
  ) async {
    final choice = _decode(await _values.read(_choiceKey));
    if (_stale(generation)) return;
    _pushkey = choice['pushkey'] as String?;
    final wanted = choice['on'] == true;
    if (config == null) {
      // The server gave its gateway up: nothing is to reach the old one.
      if (_pushkey == null) return;
      await _withdraw(browser);
      if (_pushkey == null && !_stale(generation)) {
        await _values.write(_choiceKey, null);
      }
      return;
    }
    _config = config;
    state = state.copyWith(
      status: _statusFor(browser, wanted),
      showSender: choice['sender'] != false,
      showText: choice['text'] != false,
      ask: choice['on'] == null && choice['asked'] != true,
    );
    // Every start: the browser may have replaced the subscription, the
    // homeserver may have dropped the pusher, and the language or the
    // gateway may be another. Should it fail, the pusher from before most
    // likely still works, so push stays on.
    if (state.status == WebPushStatus.on) {
      await (_renewal = _renew(browser, generation));
    } else if (!wanted && _pushkey != null) {
      // Left behind when turning on failed halfway.
      await (_renewal = _withdraw(browser));
      if (!_stale(generation)) await _save();
    }
  }

  Future<void> _renew(PushBrowser browser, int generation) async {
    try {
      await _register(browser, generation);
    } catch (error) {
      debugPrint('Could not renew push notifications: $error');
      // A refusal would be the same again.
      if (!_stale(generation)) _unsure = error is! MatrixException;
    }
  }

  /// Ends push for this account, in the browser and at the homeserver. The
  /// first is enough for nothing to be shown any more; a homeserver that
  /// cannot be reached is asked again at the next start, as long as
  /// [_pushkey] is kept.
  Future<void> _withdraw(PushBrowser browser) async {
    final generation = _generation;
    final active = ref.read(activeClientProvider);
    final pushkey = _pushkey;
    try {
      await browser.setAccount(active.storageKey, on: false);
    } catch (error) {
      debugPrint('Could not end push in the browser: $error');
    }
    if (pushkey == null) return;
    try {
      await active.client.deletePusher(
        PusherId(appId: kWebPushAppId, pushkey: pushkey),
      );
      if (!_stale(generation)) _pushkey = null;
    } catch (error) {
      debugPrint('Could not take back the pusher: $error');
    }
  }

  WebPushStatus _statusFor(PushBrowser browser, bool wanted) =>
      switch (browser.permission) {
        PushPermission.denied => WebPushStatus.blocked,
        PushPermission.granted when wanted => WebPushStatus.on,
        _ => WebPushStatus.off,
      };

  /// The permission may have been changed in the system's settings while the
  /// page was away.
  void _recheck() {
    final browser = ref.read(pushBrowserProvider);
    if (browser == null || state.busy) return;
    if (ref.read(pushConfigProvider).hasError) {
      return ref.invalidate(pushConfigProvider);
    }
    if (_config == null) return;
    final same = switch (state.status) {
      WebPushStatus.on => browser.permission == PushPermission.granted,
      WebPushStatus.blocked => browser.permission == PushPermission.denied,
      _ => browser.permission != PushPermission.denied,
    };
    if (!same) unawaited(_start(browser, _generation, _config));
  }

  /// Turns push on. Must be called straight from a tap, with nothing awaited
  /// before it: iOS asks for the permission only then.
  ///
  /// The account must stay logged in (`browser_session.dart`): one that does
  /// not is signed out as Hardline closes, and its pusher goes with it.
  Future<void> turnOn() => _change = _turnOn();

  Future<void> _turnOn() async {
    final browser = ref.read(pushBrowserProvider);
    if (browser == null || _config == null || state.busy) return;
    final generation = _generation;
    final asked = browser.askPermission();
    state = state.copyWith(busy: true, failed: false);
    try {
      final permission = await asked;
      if (_stale(generation)) return;
      if (permission != PushPermission.granted) {
        state = state.copyWith(busy: false, status: _statusFor(browser, false));
        return;
      }
      await _renewal;
      if (_stale(generation)) return;
      await _register(browser, generation);
      if (_stale(generation)) return;
      state = state.copyWith(busy: false, status: WebPushStatus.on, ask: false);
      await _save();
    } catch (error) {
      // The homeserver may have the pusher all the same.
      if (!_stale(generation)) await _withdraw(browser);
      if (!_stale(generation)) await _save();
      _fail(error, generation);
    }
  }

  /// The browser did not keep the choice to stay logged in, without which
  /// push is not turned on.
  void couldNotStay() => state = state.copyWith(failed: true);

  /// Off only once the homeserver has taken the pusher back: with another
  /// account still on here, its pushes would go on arriving.
  Future<void> turnOff() => _change = _turnOff();

  /// Off in any case, for an account that is to be logged out as Hardline
  /// closes: what the homeserver may still send is shown without its content,
  /// and the next start takes the pusher back.
  Future<void> stop() async {
    final generation = _generation;
    bool gone() => _stale(generation) || state.status != WebPushStatus.on;
    await _change;
    if (gone()) return;
    await turnOff();
    if (gone()) return;
    final browser = ref.read(pushBrowserProvider);
    if (browser == null) return;
    await _withdraw(browser);
    if (gone()) return;
    state = state.copyWith(status: WebPushStatus.off, failed: false);
    await _save();
  }

  Future<void> _turnOff() async {
    if (state.busy || state.status != WebPushStatus.on) return;
    final browser = ref.read(pushBrowserProvider)!;
    final generation = _generation;
    state = state.copyWith(busy: true, failed: false);
    try {
      await _renewal;
      if (_stale(generation)) return;
      final active = ref.read(activeClientProvider);
      if (_pushkey case final pushkey?) {
        await active.client.deletePusher(
          PusherId(appId: kWebPushAppId, pushkey: pushkey),
        );
      }
      if (_stale(generation)) return;
      _pushkey = null;
      state = state.copyWith(busy: false, status: WebPushStatus.off);
      await _save();
      await browser.setAccount(active.storageKey, on: false);
    } catch (error) {
      _fail(error, generation);
    }
  }

  Future<void> setShowSender(bool value) =>
      _change = _set(state.copyWith(showSender: value));

  Future<void> setShowText(bool value) =>
      _change = _set(state.copyWith(showText: value));

  Future<void> _set(WebPushState next) async {
    final browser = ref.read(pushBrowserProvider);
    if (browser == null || state.busy || state.status != WebPushStatus.on) {
      return;
    }
    final generation = _generation;
    final before = state;
    state = next.copyWith(busy: true, failed: false);
    try {
      await _renewal;
      if (_stale(generation)) return;
      await _register(browser, generation);
      if (_stale(generation)) return;
      state = state.copyWith(busy: false);
      await _save();
    } catch (error) {
      if (_stale(generation)) return;
      state = before;
      _unsure = true;
      await _save();
      _fail(error, generation);
    }
  }

  /// "No thanks" in the chat list: not offered there again.
  Future<void> dismissAsk() async {
    state = state.copyWith(ask: false);
    await _save();
  }

  void _fail(Object error, int generation) {
    debugPrint('Could not change push notifications: $error');
    if (_stale(generation)) return;
    state = state.copyWith(busy: false, failed: true);
  }

  /// Subscribes with the browser's push service, and tells the homeserver.
  Future<void> _register(PushBrowser browser, int generation) async {
    final config = _config!;
    final active = ref.read(activeClientProvider);
    final previous = _pushkey;
    final subscription = await browser.subscribe(config.key);
    if (_stale(generation)) return;
    // Known before the homeserver has it: should its answer get lost, the
    // pusher can still be taken back.
    _pushkey = subscription.p256dh;
    await _save();
    await browser.setAccount(active.storageKey, on: true);
    if (_stale(generation)) return;
    await active.client.postPusher(
      pusherFor(
        config: config,
        subscription: subscription,
        account: active.storageKey,
        showSender: state.showSender,
        showText: state.showText,
      ),
      // One browser has one subscription for all its accounts; without this
      // the homeserver drops the other accounts' pushers.
      append: true,
    );
    if (_stale(generation)) return;
    if (previous == null || previous == subscription.p256dh) return;
    // The subscription before this one is dead; the gateway would find out
    // with the next message, too.
    active.client
        .deletePusher(PusherId(appId: kWebPushAppId, pushkey: previous))
        .ignore();
  }

  Future<void> _save() => _values.write(
    _choiceKey,
    jsonEncode({
      if (state.status == WebPushStatus.on) 'on': true,
      if (state.status != WebPushStatus.on && !state.ask) 'on': false,
      if (!state.ask) 'asked': true,
      'sender': state.showSender,
      'text': state.showText,
      'pushkey': ?_pushkey,
    }),
  );

  Map<String, Object?> _decode(String? source) {
    if (source == null) return const {};
    try {
      final json = jsonDecode(source);
      return json is Map<String, Object?> ? json : const {};
    } on FormatException {
      return const {};
    }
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

/// How long a notification stays although its room has nothing unread: a
/// push can be here before the sync that brings its message.
const _settle = Duration(seconds: 10);

/// Forgets the accounts that leave this browser, however they do: what they
/// have on the lock screen goes, and nothing they still send is shown, even
/// when their homeserver was not reached to end the session. Kept alive by
/// the app itself, since the shell goes with the last account.
final pushAccountsProvider = Provider<void>((ref) {
  final browser = ref.watch(pushBrowserProvider);
  if (browser == null || !browser.supported) return;
  ref.listen(accountRegistryProvider, (previous, next) {
    if (previous == null) return;
    for (final entry in previous.entries) {
      if (next.byKey(entry.storageKey) != null) continue;
      unawaited(_forget(browser, entry.storageKey));
    }
  });
});

Future<void> _forget(PushBrowser browser, String storageKey) async {
  browser.setBadge(0);
  await browser.closeNotifications((account, _, _) => account == storageKey);
  try {
    await browser.setAccount(storageKey, on: false);
  } catch (error) {
    debugPrint('Could not end push for a signed-out account: $error');
  }
}

/// Whether an account outlives its tab. A provider so tests can answer.
final staysLoggedInProvider = Provider<bool Function(String storageKey)>(
  (_) => staysLoggedIn,
);

/// Asks before a click switches away from [active] at a price: an account
/// that does not stay is logged out by that, and a call ends.
Future<bool> _maySwitch(
  ProviderContainer container,
  ActiveClient active,
) async {
  final prices = [
    if (!container.read(staysLoggedInProvider)(active.storageKey))
      l10n.pushSwitchEndsSession(active.client.userID ?? ''),
    if (container.read(callControllerProvider).isInCall)
      l10n.pushSwitchLeavesCall,
  ];
  if (prices.isEmpty) return true;
  final context = container.read(appNavigatorKeyProvider).currentContext;
  if (context == null) return false;
  return confirmRoomChange(
    context,
    title: l10n.pushSwitchTitle,
    body: prices.join('\n'),
    action: l10n.switchLabel,
  );
}

/// The app's own navigator, for a click that comes while a page or a dialog
/// is over the chats.
final appNavigatorKeyProvider = Provider<GlobalKey<NavigatorState>>(
  (_) => GlobalKey<NavigatorState>(),
);

/// Opens the room of a clicked notification, takes back the notifications of
/// rooms that have been read, and keeps the number on the app's icon.
/// Kept alive by `BackgroundWorkers`.
final webPushDriverProvider = Provider<void>((ref) {
  final browser = ref.watch(pushBrowserProvider);
  if (browser == null || !browser.supported) return;
  final active = ref.watch(activeClientProvider);
  final client = active.client;
  browser.openAccount = active.storageKey;

  Future<void> openClicked() async {
    final click = await browser.takeClick((account) async {
      // An account is being added or switched: that comes first. What it
      // changes builds this anew, which asks for the click again.
      if (!ref.mounted ||
          ref.read(loginControllerProvider).busy ||
          ref.read(accountActionsProvider).busy) {
        return false;
      }
      // Open in another tab: only that one can show the chat.
      return account == active.storageKey ||
          !await accountLocks.isOpenElsewhere(account);
    });
    if (click == null || !ref.mounted) return;
    final container = ref.container;
    // Settings and the like lie over the chats, and read providers that an
    // account switch takes away.
    container
        .read(appNavigatorKeyProvider)
        .currentState
        ?.popUntil((route) => route.isFirst);
    if (click.account != active.storageKey) {
      if (!await _maySwitch(container, active)) return;
      await container
          .read(accountActionsProvider.notifier)
          .switchTo(click.account);
    }
    final opened = container.read(activeClientProvider);
    if (opened.storageKey != click.account) return;
    await opened.client.roomsLoading;
    if (opened.client.getRoomById(click.room) == null) {
      // The push was faster than the sync.
      try {
        await opened.client.onSync.stream
            .firstWhere((_) => opened.client.getRoomById(click.room) != null)
            .timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    if (container.read(activeClientProvider) != opened) return;
    final room = opened.client.getRoomById(click.room);
    if (room == null || room.membership == Membership.invite) {
      // Nothing to read yet: the list, where the invite can be answered.
      container.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      container.read(selectedRoomIdsProvider.notifier).clear(kHomeSpaceId);
      container.read(phoneTabProvider.notifier).show(PhoneTab.chats);
      return;
    }
    openRoomIn(container, click.room);
  }

  void closeInFront() {
    if (!browser.inFront) return;
    final inFront = ref.read(roomsInFrontProvider);
    unawaited(
      browser.closeNotifications(
        (account, room, _) =>
            account == active.storageKey && inFront.contains(room),
      ),
    );
  }

  // Only after a sync: until then a page that starts or comes back does not
  // know yet what arrived while it was away.
  void tidy() {
    if (ref.read(webPushProvider).status != WebPushStatus.on) return;
    closeInFront();
    final unread = {
      for (final room in client.rooms)
        if (room.notificationCount > 0 || room.membership == Membership.invite)
          room.id,
    };
    // As Synapse counts: rooms, not messages. Each time, since the worker
    // sets it as well.
    browser.setBadge(unread.length);
    final now = DateTime.now();
    unawaited(
      browser.closeNotifications(
        (account, room, shown) =>
            // One without an account only said that something had arrived.
            (account == active.storageKey || account.isEmpty) &&
            !unread.contains(room) &&
            now.difference(shown) > _settle,
      ),
    );
  }

  ref.listen(webPushProvider, (previous, next) {
    if (previous?.status == next.status) return;
    // Unavailable is also what it is while an account is being opened.
    if (next.status == WebPushStatus.on ||
        next.status == WebPushStatus.unavailable) {
      return;
    }
    browser.setBadge(0);
    if (previous?.status == WebPushStatus.on) {
      unawaited(
        browser.closeNotifications(
          (account, _, _) => account == active.storageKey,
        ),
      );
    }
  });
  unawaited(openClicked());
  final syncs = client.onSync.stream.listen((_) => tidy());
  final wakes = browser.wakes.listen((_) {
    closeInFront();
    unawaited(openClicked());
  });
  ref.onDispose(() {
    unawaited(syncs.cancel());
    unawaited(wakes.cancel());
  });
});
