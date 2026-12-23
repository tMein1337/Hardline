// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/platform/browser_push.dart';
import 'package:hardline/core/providers/bootstrap_provider.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/providers/login_state_provider.dart';
import 'package:hardline/core/storage/account_values.dart';
import 'package:hardline/features/accounts/account_entry.dart';
import 'package:hardline/features/accounts/account_registry.dart';
import 'package:hardline/features/accounts/active_client.dart';
import 'package:hardline/features/notifications/push_routes.dart';
import 'package:hardline/features/notifications/web_push.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/phone/phone_shell.dart';
import 'package:hardline/features/phone/push_ask_card.dart';
import 'package:hardline/features/settings/panes/notifications_pane.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

final _key = base64Url
    .encode([4, for (var i = 0; i < 64; i++) i])
    .replaceAll('=', '');

class _Browser implements PushBrowser {
  @override
  bool supported = true;
  @override
  bool needsHomeScreen = false;
  @override
  PushDevice device = PushDevice.iphone;
  @override
  PushPermission permission = PushPermission.ask;

  /// What the person answers when asked.
  PushPermission answer = PushPermission.granted;
  int asked = 0;
  String? config = jsonEncode({
    'gateway': 'https://push.example.org',
    'key': _key,
  });
  bool configFails = false;
  String p256dh = 'p256dh-1';
  Object? subscribeFails;
  int? badge;
  PushClick? click;
  final waking = StreamController<void>.broadcast(sync: true);

  /// Shown notifications.
  List<(String, String, DateTime)> shown = [];

  @override
  Future<String?> loadConfig() async =>
      configFails ? throw Exception('offline') : config;

  @override
  Future<PushPermission> askPermission() async {
    asked++;
    return permission = answer;
  }

  @override
  Future<PushSubscription> subscribe(String key) async {
    if (subscribeFails case final error?) throw error;
    return (
      endpoint: 'https://web.push.apple.com/x',
      p256dh: p256dh,
      auth: 'auth',
    );
  }

  @override
  Future<void> closeNotifications(
    bool Function(String account, String room, DateTime shown) when,
  ) async => shown.removeWhere((n) => when(n.$1, n.$2, n.$3));

  /// The accounts with push on; the subscription ends with the last one.
  final accounts = <String>{};

  @override
  Future<bool> setAccount(String account, {required bool on}) async {
    if (on) meanwhile?.call();
    return on ? !accounts.add(account) : accounts.remove(account);
  }

  /// What happens as an account is being noted.
  void Function()? meanwhile;

  @override
  Future<void> unsubscribe() async => p256dh = 'p256dh-new';

  @override
  Future<String?> currentKey() async => p256dh;

  String? inDoubt;

  @override
  Future<bool> maySubscriptionStay(
    String account,
    Future<bool> Function() needless,
  ) async {
    inDoubt = account;
    final stays = await needless();
    inDoubt = null;
    return stays;
  }

  @override
  Future<bool> finishEnding() async => finishing?.future ?? false;

  Completer<bool>? finishing;

  @override
  void takesNoClicks() {}

  @override
  final pageBegan = DateTime.now();

  final ending = StreamController<void>.broadcast(sync: true);

  @override
  Stream<void> get ended => ending.stream;

  final leftBehind = <String>{};

  @override
  bool isLeftBehind(String account) => leftBehind.contains(account);

  @override
  void setLeftBehind(String account, bool value) =>
      value ? leftBehind.add(account) : leftBehind.remove(account);

  final expired = <String>{};

  @override
  Future<bool> takeExpired(String database) async => expired.remove(database);

  @override
  bool inFront = true;

  @override
  String openAccount = '';

  @override
  void setBadge(String account, int count) => badge = count;

  @override
  Future<PushClick?> takeClick(
    Future<bool> Function(PushClick click) mine,
  ) async {
    final taken = click;
    if (taken == null || !await mine(taken)) return null;
    click = null;
    return taken;
  }

  @override
  Stream<void> get wakes => waking.stream;
}

class _Client extends FakeMatrixClient {
  _Client({super.me});

  bool signedOut = false;

  @override
  String? get userID => signedOut ? null : super.userID;

  Object? fails;

  /// The homeserver does what it is asked, but its answer gets lost.
  bool answerLost = false;
  int posts = 0;
  bool deleteFails = false;
  bool deleteAnswerLost = false;

  /// Holds a pusher back until completed.
  Completer<void>? hold;
  final pushers = <String, Pusher>{};
  final appended = <bool?>[];

  @override
  Future<void> postPusher(Pusher pusher, {bool? append}) async {
    posts++;
    if (fails case final error?) throw error;
    await hold?.future;
    pushers[pusher.pushkey] = pusher;
    appended.add(append);
    if (answerLost) throw Exception('no answer');
  }

  @override
  Future<void> deletePusher(PusherId pusher) async {
    if (fails case final error?) throw error;
    if (deleteFails) throw Exception('down');
    expect(pusher.appId, kWebPushAppId);
    pushers.remove(pusher.pushkey);
    if (deleteAnswerLost) throw Exception('no answer');
  }
}

class _Active extends ActiveClientController {
  _Active(this.client);
  final Client client;
  @override
  ActiveClient build() => ActiveClient(client: client, storageKey: 'acc');
  void open(Client client, String key) =>
      state = ActiveClient(client: client, storageKey: key);
}

void main() {
  late _Browser browser;
  late _Client client;
  late MemoryAccountValues values;
  var stays = true;
  Completer<void>? starting;

  setUp(() {
    starting = null;
    browser = _Browser();
    client = _Client();
    values = MemoryAccountValues();
    stays = true;
  });

  Future<ProviderContainer> container() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    return ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
        activeClientProvider.overrideWith(() => _Active(client)),
        isLoggedInProvider.overrideWithValue(true),
        bootstrapProvider.overrideWith((_) => starting?.future),
        accountValuesProvider.overrideWithValue(values),
        pushBrowserProvider.overrideWithValue(browser),
        staysLoggedInProvider.overrideWithValue((_) => stays),
      ],
    );
  }

  /// The controller, as after a start of the app.
  Future<(ProviderContainer, WebPushController)> start() async {
    final c = await container();
    addTearDown(c.dispose);
    c.listen(webPushProvider, (_, _) {});
    await pumpEventQueue();
    return (c, c.read(webPushProvider.notifier));
  }

  group('push.json', () {
    PushConfig? parse(String gateway, [String? key]) =>
        PushConfig.parse(jsonEncode({'gateway': gateway, 'key': key ?? _key}));

    test('completes the gateway address with the path of the spec', () {
      const path = 'https://push.example.org/_matrix/push/v1/notify';
      expect(parse('https://push.example.org')!.gateway.toString(), path);
      expect(parse('https://push.example.org/')!.gateway.toString(), path);
      expect(parse(path)!.gateway.toString(), path);
    });

    test('says that push was given up only with empty values', () {
      expect(readPushServer('{"gateway":"","key":""}').givenUp, isTrue);
      expect(readPushServer(null).givenUp, isFalse);
      expect(readPushServer('<html>').givenUp, isFalse);
      expect(readPushServer('{}').givenUp, isFalse);
    });

    test('is nothing unless it names an https gateway and a real key', () {
      expect(PushConfig.parse(null), isNull);
      expect(PushConfig.parse('<!DOCTYPE html>'), isNull);
      expect(PushConfig.parse('[]'), isNull);
      expect(PushConfig.parse('{"gateway":"","key":""}'), isNull);
      expect(parse('http://push.example.org'), isNull);
      expect(parse('push.example.org'), isNull);
      expect(parse('https://push.example.org', 'short'), isNull);
      expect(parse('https://push.example.org', 'not base64!'), isNull);
    });
  });

  test('without a gateway there is no push', () async {
    browser.config = null;
    final (c, _) = await start();
    expect(c.read(webPushProvider).status, WebPushStatus.unavailable);
  });

  test(
    'in a browser on an iPhone, sign-in points to the Home Screen',
    () async {
      browser
        ..supported = false
        ..needsHomeScreen = true;
      final (c, _) = await start();
      c.listen(pushNeedsHomeScreenProvider, (_, _) {});
      await pumpEventQueue();
      expect(c.read(pushNeedsHomeScreenProvider), isTrue);
      expect(c.read(webPushProvider).status, WebPushStatus.unavailable);
    },
  );

  test('without a gateway sign-in says nothing of it', () async {
    browser
      ..needsHomeScreen = true
      ..config = null;
    final (c, _) = await start();
    c.listen(pushNeedsHomeScreenProvider, (_, _) {});
    await pumpEventQueue();
    expect(c.read(pushNeedsHomeScreenProvider), isFalse);
  });

  test('turning on asks at once, then sets the pusher', () async {
    final (c, push) = await start();
    expect(c.read(webPushProvider).ask, isTrue);
    final done = push.turnOn();
    // iOS only answers within the tap.
    expect(browser.asked, 1);
    await done;

    final state = c.read(webPushProvider);
    expect(state.status, WebPushStatus.on);
    expect(state.ask, isFalse);
    expect(client.appended, [true]);
    final json = client.pushers['p256dh-1']!.toJson();
    expect(json['app_id'], 'com.mein1337.hardline.web');
    expect(json['kind'], 'http');
    final data = json['data']! as Map;
    expect(data['url'], 'https://push.example.org/_matrix/push/v1/notify');
    expect(data['endpoint'], 'https://web.push.apple.com/x');
    expect(data['auth'], 'auth');
    expect(data['events_only'], isTrue);
    expect(data.containsKey('format'), isFalse);
    expect(data['default_payload'], {
      'hardline': {
        'account': 'acc',
        'who': true,
        'text': true,
        'words': {
          'message': 'New message',
          'call': isNotEmpty,
          'invited': contains('{name}'),
        },
      },
    });
  });

  test('without names the homeserver sends only ids', () async {
    final (c, push) = await start();
    await push.turnOn();
    await push.setShowSender(false);
    final data = client.pushers['p256dh-1']!.toJson()['data']! as Map;
    expect(data['format'], 'event_id_only');
    final hardline = (data['default_payload'] as Map)['hardline'] as Map;
    expect(hardline['who'], isFalse);
    expect(hardline['text'], isFalse);
    expect(c.read(webPushProvider).showText, isTrue);
  });

  test('a refusal leaves push blocked until the settings allow it', () async {
    browser.answer = PushPermission.denied;
    final (c, push) = await start();
    await push.turnOn();
    expect(c.read(webPushProvider).status, WebPushStatus.blocked);
    expect(client.pushers, isEmpty);

    browser.permission = PushPermission.granted;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
  });

  test('a failure leaves push off and says so', () async {
    client.fails = Exception('down');
    final (c, push) = await start();
    await push.turnOn();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
    expect(c.read(webPushProvider).failed, isTrue);
    expect(c.read(webPushProvider).busy, isFalse);

    client.fails = null;
    await push.turnOn();
    expect(c.read(webPushProvider).status, WebPushStatus.on);
    expect(c.read(webPushProvider).failed, isFalse);
  });

  test('a failed change goes back to what the homeserver has', () async {
    final (c, push) = await start();
    await push.turnOn();
    await push.setShowSender(false);
    client.fails = Exception('down');
    await push.setShowSender(true);
    expect(c.read(webPushProvider).showSender, isFalse);
    expect(c.read(webPushProvider).failed, isTrue);
    c.dispose();

    client.fails = null;
    final (again, _) = await start();
    expect(again.read(webPushProvider).showSender, isFalse);
  });

  test('a renewal that keeps failing is not repeated with each sync', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    client.fails = Exception('down');
    client.posts = 0;
    await start();
    for (var i = 0; i < 5; i++) {
      client.synced();
      await pumpEventQueue();
    }
    expect(client.posts, 1);
  });

  test('syncs do not repeat a renewal that is on its way', () async {
    final (_, push) = await start();
    await push.turnOn();
    client.answerLost = true;
    await push.setShowText(false);
    client
      ..answerLost = false
      ..posts = 0
      ..hold = Completer();
    for (var i = 0; i < 5; i++) {
      client.synced();
      await pumpEventQueue();
    }
    client.hold!.complete();
    await pumpEventQueue();
    expect(client.posts, 1);
  });

  test('a renewal the homeserver refuses is said', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    client.fails = MatrixException.fromJson({
      'errcode': 'M_MISSING_PARAM',
      'error': '',
    });
    final (second, _) = await start();
    expect(second.read(webPushProvider).status, WebPushStatus.on);
    expect(second.read(webPushProvider).failed, isTrue);
  });

  test('stopping is remembered while a renewal still waits', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    client.hold = Completer();
    final (second, waiting) = await start();
    final stopping = waiting.stop();
    await pumpEventQueue();
    second.dispose();
    client.hold!.complete();
    client.hold = null;
    await stopping.catchError((Object _) {});
    final (third, _) = await start();
    expect(third.read(webPushProvider).status, WebPushStatus.off);
    expect(client.pushers, isEmpty);
  });

  test('what is hidden reaches the homeserver though another account is '
      'opened meanwhile', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    final hold = client.hold = Completer();
    final (c, waiting) = await start();
    final hiding = waiting.setShowSender(false);
    await pumpEventQueue();
    (c.read(activeClientProvider.notifier) as _Active).open(
      _Client(me: '@other:x'),
      'other',
    );
    await pumpEventQueue();
    hold.complete();
    await hiding;
    expect(client.pushers.values.single.data.format, 'event_id_only');
  });

  test('turning off holds though it fails once another account is '
      'open', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    final hold = client.hold = Completer();
    final (c, waiting) = await start();
    final ending = waiting.turnOff();
    await pumpEventQueue();
    (c.read(activeClientProvider.notifier) as _Active).open(
      _Client(me: '@other:x'),
      'other',
    );
    await pumpEventQueue();
    client.deleteFails = true;
    hold.complete();
    await ending;
    expect(browser.accounts, isEmpty);
    expect(browser.leftBehind, {'acc'});
    c.dispose();
    client.deleteFails = false;
    final (again, _) = await start();
    expect(again.read(webPushProvider).status, WebPushStatus.off);
    expect(client.pushers, isEmpty);
  });

  test('turning off whose answer was lost puts the pusher back', () async {
    final (c, push) = await start();
    await push.turnOn();
    client.deleteAnswerLost = true;
    await push.turnOff();
    expect(client.pushers, isEmpty);
    client.synced();
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.on);
    expect(client.pushers, hasLength(1));
  });

  test('turning off without the homeserver leaves push on', () async {
    final (c, push) = await start();
    await push.turnOn();
    client.fails = Exception('down');
    await push.turnOff();
    expect(c.read(webPushProvider).status, WebPushStatus.on);
    expect(c.read(webPushProvider).failed, isTrue);
    expect(browser.accounts, {'acc'});
  });

  test('a restart renews the pusher and drops one left behind', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();

    browser.p256dh = 'p256dh-2';
    final (second, _) = await start();
    expect(second.read(webPushProvider).status, WebPushStatus.on);
    expect(second.read(webPushProvider).ask, isFalse);
    expect(client.pushers.keys, ['p256dh-2']);
    second.dispose();

    // The new pushkey was kept.
    browser.p256dh = 'p256dh-3';
    await start();
    expect(client.pushers.keys, ['p256dh-3']);
  });

  test('a restart that cannot renew keeps push on', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    browser.subscribeFails = Exception('offline');
    final (c, _) = await start();
    expect(c.read(webPushProvider).status, WebPushStatus.on);
  });

  test('turning off removes the pusher and is remembered', () async {
    final (first, push) = await start();
    await push.turnOn();
    await push.turnOff();
    expect(client.pushers, isEmpty);
    first.dispose();
    final (c, _) = await start();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
    expect(c.read(webPushProvider).ask, isFalse);
    expect(client.pushers, isEmpty);
  });

  test('read rooms lose their notifications, and the badge follows', () async {
    client.addRoom('!read:x');
    client.addRoom('!unread:x').notificationCount = 2;
    final (c, push) = await start();
    c.listen(webPushDriverProvider, (_, _) {});
    await push.turnOn();
    final before = DateTime.now().subtract(const Duration(minutes: 1));
    browser.shown = [
      ('acc', '!read:x', before),
      ('acc', '!read:x', DateTime.now()),
      ('acc', '!unread:x', before),
      ('other', '!read:x', before),
    ];
    // Something sent from here says nothing about what is unread.
    client.onSync.add(SyncUpdate(nextBatch: ''));
    await pumpEventQueue();
    expect(browser.shown, hasLength(4));
    client.synced();
    await pumpEventQueue();
    // The new one may be ahead of its sync; the other account has its own.
    expect(browser.badge, 2);
    expect(browser.shown.map((n) => (n.$1, n.$2)), [
      ('acc', '!read:x'),
      ('acc', '!unread:x'),
      ('other', '!read:x'),
    ]);
    // The next one was asked for after it.
    client.synced();
    await pumpEventQueue();
    expect(browser.badge, 1);
    expect(browser.shown.map((n) => (n.$1, n.$2)), [
      ('acc', '!unread:x'),
      ('other', '!read:x'),
    ]);
  });

  test('a lost answer leaves no pusher behind', () async {
    client.answerLost = true;
    final (c, push) = await start();
    await push.turnOn();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
    expect(c.read(webPushProvider).failed, isTrue);
    expect(client.pushers, isEmpty);
    expect(browser.accounts, isEmpty);
  });

  test('what cannot be taken back then goes at the next start', () async {
    final (first, push) = await start();
    client.answerLost = true;
    client.deleteFails = true;
    await push.turnOn();
    expect(client.pushers, hasLength(1));
    first.dispose();
    client.deleteFails = false;
    final (c, _) = await start();
    expect(client.pushers, isEmpty);
    expect(c.read(webPushProvider).ask, isTrue);
  });

  test('turning off waits for the renewal of the start', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    client.hold = Completer();
    final (c, again) = await start();
    final off = again.turnOff();
    await pumpEventQueue();
    client.hold!.complete();
    await off;
    expect(c.read(webPushProvider).status, WebPushStatus.off);
    expect(client.pushers, isEmpty);
    expect(browser.accounts, isEmpty);
  });

  test('a server without a gateway any more ends push', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    final config = browser.config;
    browser.config = '{"gateway":"","key":""}';
    final (c, _) = await start();
    expect(c.read(webPushProvider).status, WebPushStatus.unavailable);
    expect(client.pushers, isEmpty);
    // Until there is one again.
    c.dispose();
    browser.config = config;
    final (again, _) = await start();
    expect(again.read(webPushProvider).status, WebPushStatus.on);
    expect(client.pushers, hasLength(1));
  });

  test('a push.json missing for a while keeps the choice', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    final config = browser.config;
    browser.config = null;
    final (missing, _) = await start();
    // The homeserver goes on sending to the gateway it knows.
    expect(missing.read(webPushProvider).status, WebPushStatus.on);
    expect(missing.read(webPushProvider).hasGateway, isFalse);
    expect(client.posts, 1);
    missing.dispose();
    browser.config = config;
    final (c, _) = await start();
    expect(c.read(webPushProvider).status, WebPushStatus.on);
  });

  test('push can be turned off without push.json, or an answer', () async {
    for (final fails in [false, true]) {
      final (first, push) = await start();
      await push.turnOn();
      first.dispose();
      final config = browser.config;
      if (fails) {
        browser.configFails = true;
      } else {
        browser.config = null;
      }
      final (c, again) = await start();
      expect(c.read(webPushProvider).status, WebPushStatus.on);
      browser.shown = [('acc', '!a:x', DateTime.now())];
      await again.turnOff();
      expect(c.read(webPushProvider).status, WebPushStatus.unavailable);
      expect(client.pushers, isEmpty);
      expect(browser.shown, isEmpty);
      c.dispose();
      browser
        ..config = config
        ..configFails = false;
    }
  });

  test(
    'a session ended from elsewhere leaves the subscription alone',
    () async {
      final (c, _) = await start();
      for (final (answer, ends) in [
        ('{"errcode":"M_UNKNOWN_TOKEN"}', false),
        ('{"errcode":"M_UNKNOWN_TOKEN","soft_logout":true}', true),
      ]) {
        browser.p256dh = 'p256dh-1';
        browser.accounts.add('other');
        await abandonPush(c, 'other', TypeError(), (
          http: MockClient((_) async {
            // Should the page close now.
            expect(browser.inDoubt, 'other');
            return http.Response(answer, 401);
          }),
          homeserver: Uri.parse('https://example.org'),
          token: 'secret',
        ));
        await pumpEventQueue();
        expect(browser.p256dh == 'p256dh-new', ends);
        expect(browser.inDoubt, isNull);
      }
    },
  );

  test('an account that does not stay is not renewed', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    stays = false;
    final (c, _) = await start();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
    expect(client.pushers, isEmpty);
    expect(browser.accounts, isEmpty);
  });

  test('stopping works before the server has answered', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    browser.configFails = true;
    final (c, again) = await start();
    await again.stop();
    expect(client.pushers, isEmpty);
    browser.configFails = false;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
  });

  test("another person's choice is not taken over", () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    client = _Client(me: '@bob:example.org');
    final (c, _) = await start();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
    expect(c.read(webPushProvider).ask, isTrue);
    expect(client.pushers, isEmpty);
  });

  test('a server that does not answer changes nothing', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    browser.configFails = true;
    await start();
    expect(client.pushers, hasLength(1));
    expect(browser.accounts, {'acc'});
  });

  test('a change whose answer was lost is put right with a sync', () async {
    final (c, push) = await start();
    await push.turnOn();
    await push.setShowSender(false);
    client.answerLost = true;
    await push.setShowSender(true);
    Object? format() =>
        (client.pushers['p256dh-1']!.toJson()['data']! as Map)['format'];
    expect(format(), isNull);
    client.answerLost = false;
    client.synced();
    await pumpEventQueue();
    expect(c.read(webPushProvider).showSender, isFalse);
    expect(format(), 'event_id_only');
  });

  test('an account that no longer stays has no push, come what may', () async {
    final (c, push) = await start();
    await push.turnOn();
    client.fails = Exception('down');
    final changing = push.setShowText(false);
    await push.stop();
    await changing;
    expect(c.read(webPushProvider).status, WebPushStatus.off);
    expect(browser.accounts, isEmpty);
  });

  test('blocked, nothing is sent until it is allowed again', () async {
    final (c, push) = await start();
    await push.turnOn();
    browser.permission = PushPermission.denied;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.blocked);
    expect(client.pushers, isEmpty);
    browser.permission = PushPermission.granted;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.on);
    expect(client.pushers, hasLength(1));
  });

  test('an account left unreachable takes the subscription along', () async {
    final (c, push) = await start();
    await push.turnOn();
    await browser.setAccount('other', on: true);
    final abandon = Provider(
      (ref) =>
          (String key, Object error) => abandonPush(ref.container, key, error),
    );
    await c.read(abandon)(
      'other',
      MatrixException.fromJson({'errcode': 'M_UNKNOWN_TOKEN', 'error': ''}),
    );
    await c.read(abandon)('never on', Exception('down'));
    expect(browser.p256dh, 'p256dh-1');
    await c.read(abandon)(
      'other',
      MatrixException.fromJson({
        'errcode': 'M_UNKNOWN_TOKEN',
        'error': '',
        'soft_logout': true,
      }),
    );
    await pumpEventQueue();
    expect(client.pushers.keys, ['p256dh-new']);
    expect(c.read(webPushProvider).status, WebPushStatus.on);
  });

  test('a subscription another tab ended is replaced', () async {
    final (c, push) = await start();
    await push.turnOn();
    await browser.unsubscribe();
    // The other one found a new key.
    browser.config = jsonEncode({
      'gateway': 'https://new.example.org',
      'key': _key,
    });
    final posts = client.posts;
    browser.ending.add(null);
    await pumpEventQueue();
    expect(client.posts, posts + 1);
    expect(
      '${client.pushers['p256dh-new']!.data.url}',
      startsWith('https://new.example.org/'),
    );
    expect(c.read(webPushProvider).status, WebPushStatus.on);
  });

  test('turning on goes on while another account is given up', () async {
    final (c, push) = await start();
    await browser.setAccount('other', on: true);
    client.hold = Completer();
    final turning = push.turnOn();
    await pumpEventQueue();
    await abandonPush(c, 'other', Exception('down'));
    client.hold!.complete();
    client.hold = null;
    await turning;
    expect(c.read(webPushProvider).status, WebPushStatus.on);
    client.synced();
    await pumpEventQueue();
    expect(client.pushers.keys, ['p256dh-new']);
  });

  test('an account whose pusher stayed behind ends the subscription '
      'when it is cleared away', () async {
    final (c, push) = await start();
    await push.turnOn();
    client.fails = Exception('down');
    await push.stop();
    expect(browser.leftBehind, {'acc'});
    await abandonPush(c, 'acc');
    expect(browser.p256dh, 'p256dh-new');
    expect(browser.leftBehind, isEmpty);
  });

  test('turning on again that fails stays off', () async {
    final (c, push) = await start();
    await push.turnOn();
    browser.permission = PushPermission.ask;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
    client.fails = Exception('down');
    await push.turnOn();
    client.fails = null;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
  });

  test('turning on that cannot start takes back what was changed', () async {
    browser.config = null;
    final (_, push) = await start();
    var failed = false;
    await push.turnOn(onFailed: () => failed = true);
    expect(failed, isTrue);
  });

  test('a subscription the browser replaced is renewed on return', () async {
    final (_, push) = await start();
    await push.turnOn();
    browser.waking.add(null);
    await pumpEventQueue();
    expect(client.posts, 1);
    browser.p256dh = 'p256dh-2';
    browser.waking.add(null);
    await pumpEventQueue();
    expect(client.pushers.keys, ['p256dh-2']);
  });

  test('a new gateway is found when the page comes back', () async {
    final (_, push) = await start();
    await push.turnOn();
    browser.config = jsonEncode({
      'gateway': 'https://new.example.org',
      'key': _key,
    });
    browser.waking.add(null);
    await pumpEventQueue();
    expect(client.posts, 1);
    push.configRead = DateTime.now().subtract(const Duration(hours: 2));
    browser.waking.add(null);
    await pumpEventQueue();
    expect(client.posts, 2);
    expect(
      '${client.pushers.values.single.data.url}',
      startsWith('https://new.example.org/'),
    );
  });

  test('a change is stored before the homeserver answers', () async {
    final (c, push) = await start();
    await push.turnOn();
    client.hold = Completer();
    final changing = push.setShowSender(false);
    await pumpEventQueue();
    expect(
      jsonDecode((await values.read('web_push'))!),
      containsPair('sender', false),
    );
    client.hold!.completeError(Exception('down'));
    await changing;
    expect(c.read(webPushProvider).showSender, isTrue);
    expect(
      jsonDecode((await values.read('web_push'))!),
      containsPair('sender', true),
    );
  });

  test('push turned off as the page closes stays off', () async {
    final (first, push) = await start();
    await push.turnOn();
    await push.turnOff();
    first.dispose();
    // What the page did not get to.
    browser.accounts.add('acc');
    final (second, _) = await start();
    expect(second.read(webPushProvider).status, WebPushStatus.off);
    expect(browser.accounts, isEmpty);
  });

  test('while push.json cannot be had, what was known goes on', () async {
    final (c, push) = await start();
    await push.turnOn();
    browser.configFails = true;
    push.configRead = DateTime.now().subtract(const Duration(hours: 2));
    browser.waking.add(null);
    await pumpEventQueue();
    browser.p256dh = 'p256dh-2';
    browser.waking.add(null);
    await pumpEventQueue();
    expect(client.pushers.keys, ['p256dh-2']);
    browser.shown = [('acc', '!a:x', DateTime.now())];
    await push.stop();
    expect(browser.shown, isEmpty);
    expect(c.read(webPushProvider).status, WebPushStatus.off);
  });

  test('a subscription another page ended is replaced without '
      'push.json, too', () async {
    for (final fails in [false, true]) {
      final (c, push) = await start();
      await push.turnOn();
      final config = browser.config;
      if (fails) {
        browser.configFails = true;
      } else {
        browser.config = null;
      }
      browser.p256dh = 'p256dh-$fails';
      browser.ending.add(null);
      await pumpEventQueue();
      client.synced();
      await pumpEventQueue();
      expect(client.pushers.keys, contains('p256dh-$fails'));
      c.dispose();
      browser
        ..config = config
        ..configFails = false;
    }
  });

  test('signing out during a renewal leaves no account behind', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    browser.accounts.clear();
    browser.meanwhile = () => client.signedOut = true;
    await start();
    expect(browser.accounts, isEmpty);
    expect(client.posts, 1);
  });

  test('nothing is written for an account that has left', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    final hold = client.hold = Completer();
    final (c, waiting) = await start();
    final stopping = waiting.stop();
    await pumpEventQueue();
    (c.read(activeClientProvider.notifier) as _Active).open(
      _Client(me: '@other:x'),
      'other',
    );
    await pumpEventQueue();
    pushSessionEnded(c, 'acc');
    await values.write('web_push', null);
    hold.complete();
    await stopping;
    expect(await values.read('web_push'), isNull);
  });

  test('what the start ends is replaced for the account on screen', () async {
    final finishing = browser.finishing = Completer<bool>();
    final (c, push) = await start();
    c.listen(pushAccountsProvider, (_, _) {});
    await push.turnOn();
    browser.p256dh = 'p256dh-2';
    finishing.complete(true);
    await pumpEventQueue();
    expect(client.pushers.keys, ['p256dh-2']);
  });

  test('a pusher that was replaced goes, if only later', () async {
    final (first, before) = await start();
    await before.turnOn();
    browser.p256dh = 'p256dh-2';
    client.fails = Exception('down');
    browser.waking.add(null);
    await pumpEventQueue();
    client.fails = null;
    first.dispose();
    final (_, push) = await start();
    expect(client.pushers.keys, ['p256dh-2']);
    browser.p256dh = 'p256dh-3';
    client.deleteFails = true;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(client.pushers, hasLength(2));
    client.deleteFails = false;
    await push.turnOff();
    expect(client.pushers, isEmpty);
  });

  test('an account does not get what one that ran out left behind', () async {
    final (_, push) = await start();
    browser.leftBehind.add('acc');
    await push.turnOn();
    expect(client.pushers.keys, ['p256dh-new']);
    // Its own is no reason.
    browser.p256dh = 'p256dh-1';
    client.deleteFails = true;
    await push.stop();
    expect(browser.leftBehind, {'acc'});
    client.deleteFails = false;
    await push.turnOn();
    expect(browser.p256dh, 'p256dh-1');
  });

  test('push given up stays away when the page comes back', () async {
    final (first, push) = await start();
    await push.turnOn();
    first.dispose();
    browser.config = '{"gateway":"","key":""}';
    client.deleteFails = true;
    final (c, _) = await start();
    expect(client.pushers, isNotEmpty);
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.unavailable);
    client.deleteFails = false;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(client.pushers, isEmpty);
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.unavailable);
  });

  test('an account opened while push.json cannot be had shows its '
      'push', () async {
    final (c, push) = await start();
    await push.turnOn();
    browser.configFails = true;
    push.configRead = DateTime.now().subtract(const Duration(hours: 2));
    browser.waking.add(null);
    await pumpEventQueue();
    final active = c.read(activeClientProvider.notifier) as _Active;
    active.open(_Client(me: '@other:x'), 'other');
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.unavailable);
    active.open(client, 'acc');
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.on);
  });

  test('coming back asks the server again that did not answer', () async {
    browser.configFails = true;
    final (c, _) = await start();
    expect(c.read(webPushProvider).status, WebPushStatus.unavailable);
    browser.configFails = false;
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(webPushProvider).status, WebPushStatus.off);
  });

  test('before a sync only the chat in front loses its notification', () async {
    client.addRoom('!a:x');
    client.addRoom('!b:x');
    final (c, push) = await start();
    c.listen(webPushDriverProvider, (_, _) {});
    await push.turnOn();
    browser.badge = 7;
    final before = DateTime.now().subtract(const Duration(minutes: 1));
    browser.shown = [('acc', '!a:x', before), ('acc', '!b:x', before)];
    c
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: c.read(selectedSpaceIdProvider), roomId: '!a:x');
    browser.waking.add(null);
    await pumpEventQueue();
    expect(browser.shown.map((n) => n.$2), ['!b:x']);
    expect(browser.badge, 7);
  });

  test('an account that leaves takes its notifications along', () async {
    final c = await container();
    addTearDown(c.dispose);
    c.listen(pushAccountsProvider, (_, _) {});
    final registry = c.read(accountRegistryProvider.notifier);
    for (final key in ['acc', 'other']) {
      await registry.upsert(
        AccountEntry(storageKey: key, userId: '@$key:x', homeserver: 'x'),
      );
      await browser.setAccount(key, on: true);
    }
    browser.shown = [
      ('acc', '!a:x', DateTime.now()),
      ('other', '!a:x', DateTime.now()),
    ];
    await registry.remove('other');
    await pumpEventQueue();
    expect(browser.shown.map((n) => n.$1), ['acc']);
    expect(browser.accounts, {'acc'});
  });

  test('turning off clears the lock screen', () async {
    client.addRoom('!unread:x').notificationCount = 1;
    final (c, push) = await start();
    c.listen(webPushDriverProvider, (_, _) {});
    await push.turnOn();
    client.synced();
    await pumpEventQueue();
    expect(browser.badge, 1);
    browser.shown = [('acc', '!unread:x', DateTime.now())];
    await push.turnOff();
    await pumpEventQueue();
    expect(browser.shown, isEmpty);
  });

  test('a click opens the chat, one on an invite the list', () async {
    client.addRoom('!room:x');
    client.addRoom('!invite:x', membership: Membership.invite);
    final (c, _) = await start();
    c.listen(webPushDriverProvider, (_, _) {});
    browser.click = (account: 'acc', room: '!room:x', at: DateTime.now());
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(selectedRoomIdProvider), '!room:x');

    browser.click = (account: 'acc', room: '!invite:x', at: DateTime.now());
    browser.waking.add(null);
    await pumpEventQueue();
    expect(c.read(selectedRoomIdProvider), isNull);
    expect(c.read(phoneTabProvider), PhoneTab.home);

    // One that comes late does not take the person away from where they went.
    browser.click = (account: 'acc', room: '!late:x', at: DateTime.now());
    browser.waking.add(null);
    await pumpEventQueue();
    c.read(phoneTabProvider.notifier).show(PhoneTab.you);
    client.addRoom('!late:x');
    client.synced();
    await pumpEventQueue();
    expect(c.read(selectedRoomIdProvider), isNull);
  });

  test('a click waits until the app has started', () async {
    client.addRoom('!room:x');
    final starts = starting = Completer<void>();
    final (c, _) = await start();
    browser.click = (account: 'acc', room: '!room:x', at: DateTime.now());
    c.listen(webPushDriverProvider, (_, _) {});
    await pumpEventQueue();
    expect(browser.click, isNotNull);
    expect(c.read(selectedRoomIdProvider), isNull);
    starts.complete();
    await pumpEventQueue();
    expect(c.read(selectedRoomIdProvider), '!room:x');
  });

  test('what the session worker ended keeps the subscription, unless only '
      'the token ran out', () async {
    final (c, _) = await start();
    for (final key in ['a', 'b']) {
      browser.leftBehind.add(key);
    }
    browser.expired.add('db_b');
    await pushSessionCleared(c, 'a', 'db_a');
    expect(browser.leftBehind, {'b'});
    expect(browser.p256dh, isNot('p256dh-new'));
    await pushSessionCleared(c, 'b', 'db_b');
    expect(browser.leftBehind, isEmpty);
    expect(browser.p256dh, 'p256dh-new');
  });

  testWidgets('a click closes pages over the chats, but not every one', (
    tester,
  ) async {
    client.addRoom('!room:x');
    final c = await container();
    addTearDown(c.dispose);
    final routes = c.read(pushRoutesProvider);
    final draft = ValueNotifier(false);
    addTearDown(draft.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          navigatorObservers: [routes],
          home: Consumer(
            builder: (_, ref, _) {
              ref.watch(webPushDriverProvider);
              return UnsavedInput(
                unsaved: () => draft.value,
                child: const Text('chats'),
              );
            },
          ),
        ),
      ),
    );
    final navigator = routes.navigator!;
    final context = navigator.context;
    Future<void> click() async {
      browser.click = (account: 'acc', room: '!room:x', at: DateTime.now());
      browser.waking.add(null);
      await tester.pumpAndSettle();
    }

    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Text('recovery key'),
      ),
    );
    await tester.pumpAndSettle();
    await click();
    expect(find.text('recovery key'), findsOneWidget);
    expect(c.read(selectedRoomIdProvider), isNull);

    browser.click = null;
    navigator.pop();
    final typed = TextEditingController(text: 'filled in');
    addTearDown(typed.dispose);
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(child: TextField(controller: typed)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'half a name');
    await click();
    expect(find.text('half a name'), findsOneWidget);

    // It waits for the dialog, no longer.
    navigator.pop();
    await tester.pumpAndSettle();
    expect(c.read(selectedRoomIdProvider), '!room:x');

    // One field with something unsaved is enough, whatever the others say.
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => Column(
          children: [
            for (final unsaved in [true, false])
              UnsavedInput(
                unsaved: () => unsaved,
                child: const SizedBox.shrink(),
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(routes.mustStay(switching: false), isTrue);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(routes.mustStay(switching: false), isFalse);

    // On the page of the chats itself, until a sync finds it gone.
    c.read(selectedRoomIdsProvider.notifier).clear(kHomeSpaceId);
    c.read(selectedRoomIdsProvider.notifier).clear(kOtherRoomsId);
    draft.value = true;
    await click();
    expect(c.read(selectedRoomIdProvider), isNull);
    // Unless the person has gone somewhere else by then.
    c.read(phoneTabProvider.notifier).show(PhoneTab.you);
    draft.value = false;
    client.synced();
    await tester.pumpAndSettle();
    expect(c.read(selectedRoomIdProvider), isNull);
    draft.value = true;
    await click();
    draft.value = false;
    client.synced();
    await tester.pumpAndSettle();
    expect(c.read(selectedRoomIdProvider), '!room:x');

    // Nor one whose fields are locked while it sends what was typed.
    final locked = ValueNotifier(false);
    addTearDown(locked.dispose);
    final sent = TextEditingController();
    addTearDown(sent.dispose);
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          child: ValueListenableBuilder(
            valueListenable: locked,
            builder: (_, value, _) =>
                TextField(controller: sent, enabled: !value),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'New room');
    locked.value = true;
    await tester.pumpAndSettle();
    expect(routes.mustStay(switching: false), isTrue);
    navigator.pop();
    await tester.pumpAndSettle();

    // Neither a search is worth keeping, nor what was filled in already.
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          child: TextField(
            controller: typed,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'invoice');
    await click();
    expect(find.text('invoice'), findsNothing);
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(child: TextField(controller: typed)),
      ),
    );
    await tester.pumpAndSettle();
    await click();
    expect(find.byType(TextField), findsNothing);
    expect(c.read(selectedRoomIdProvider), '!room:x');
    c.read(selectedRoomIdsProvider.notifier).clear(kHomeSpaceId);
    c.read(selectedRoomIdsProvider.notifier).clear(kOtherRoomsId);
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Text('settings')),
      ),
    );
    await tester.pumpAndSettle();
    // Over the chat, its notifications stay.
    expect(routes.coversChats, isTrue);
    await click();
    expect(routes.coversChats, isFalse);
    expect(find.text('settings'), findsNothing);
    expect(c.read(selectedRoomIdProvider), '!room:x');
  });

  group('widgets', () {
    Future<ProviderContainer> pump(WidgetTester tester, Widget child) async {
      debugPhoneLayoutEverywhere = true;
      addTearDown(() => debugPhoneLayoutEverywhere = false);
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = await container();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(body: child),
          ),
        ),
      );
      addTearDown(c.dispose);
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets('the card in Chats turns push on and goes', (tester) async {
      await pump(tester, const Column(children: [PushAskCard()]));
      expect(find.text('Get notified on this iPhone'), findsOneWidget);
      for (final key in ['push_ask_no', 'push_ask_yes']) {
        expect(
          tester.getSize(find.byKey(Key(key))).height,
          greaterThanOrEqualTo(kPhoneTouchTarget),
        );
      }
      await tester.tap(find.byKey(const Key('push_ask_yes')));
      await tester.pumpAndSettle();
      expect(client.pushers, hasLength(1));
      expect(find.byKey(const Key('push_ask')), findsNothing);
    });

    testWidgets('"No thanks" hides the card for good', (tester) async {
      await pump(tester, const Column(children: [PushAskCard()]));
      await tester.tap(find.byKey(const Key('push_ask_no')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('push_ask')), findsNothing);
      // As after a restart.
      await pump(tester, const Column(children: [PushAskCard()]));
      expect(find.byKey(const Key('push_ask')), findsNothing);
    });

    testWidgets('an account that does not stay is asked about it first', (
      tester,
    ) async {
      stays = false;
      await pump(tester, const Column(children: [PushAskCard()]));
      await tester.tap(find.byKey(const Key('push_ask_yes')));
      await tester.pumpAndSettle();
      expect(browser.asked, 0);
      expect(find.text('Stay logged in on this iPhone?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(browser.asked, 0);
      expect(find.byKey(const Key('push_ask')), findsOneWidget);
    });

    testWidgets('settings: push takes the place of the desktop switches', (
      tester,
    ) async {
      await pump(tester, const NotificationsPane());
      expect(find.byKey(const Key('settings_push')), findsOneWidget);
      expect(
        find.byKey(const Key('settings_notifications_desktop')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('settings_notifications_quiet_hours')),
        findsNothing,
      );
      expect(find.byKey(const Key('settings_push_sender')), findsNothing);

      await tester.tap(find.byKey(const Key('settings_push_on')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_push_sender')));
      await tester.pumpAndSettle();
      final data = client.pushers['p256dh-1']!.toJson()['data']! as Map;
      expect(data['format'], 'event_id_only');
    });

    testWidgets('settings: blocked by the iPhone', (tester) async {
      browser.permission = PushPermission.denied;
      await pump(tester, const NotificationsPane());
      expect(find.byKey(const Key('settings_push_unblock')), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_push_on')));
      await tester.pumpAndSettle();
      expect(browser.asked, 0);
    });
  });
}
