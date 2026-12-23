// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

/// What the page may do about notifications, as the browser says.
enum PushPermission {
  /// Not asked yet, or the question was closed without an answer.
  ask,
  granted,

  /// Refused. Only the browser's or the system's own settings undo it.
  denied,
}

/// Which device this is, for texts that name it.
enum PushDevice { iphone, ipad, other }

/// A browser's subscription to its push service: where to send, and the keys
/// to encrypt for it.
typedef PushSubscription = ({String endpoint, String p256dh, String auth});

/// A notification that was clicked: the account and the room it was for, and
/// when.
typedef PushClick = ({String account, String room, DateTime at});

/// What push notifications need from the browser. The web build's is
/// `browserPush()` in `browser_push_web.dart`; the desktop has none, and
/// tests bring their own.
abstract interface class PushBrowser {
  /// Whether this page can receive pushes at all. On an iPhone or iPad only
  /// a web app opened from the Home Screen can.
  bool get supported;

  /// Whether adding the page to the Home Screen would make [supported] true:
  /// an iPhone or iPad with the page open in a browser.
  bool get needsHomeScreen;

  PushDevice get device;

  PushPermission get permission;

  /// The text of `push.json`, which names the server's push gateway, or null
  /// where there is none. Throws when the server did not answer.
  Future<String?> loadConfig();

  /// Asks for the permission. Must be called straight from a tap: iOS
  /// answers nothing else.
  Future<PushPermission> askPermission();

  /// The page's subscription for the gateway's public [key], a new one if it
  /// has none yet or has one for another key. Other pages hear of the latter
  /// ([ended]).
  Future<PushSubscription> subscribe(String key);

  /// Closes the notifications [when] picks, by account, room and the time
  /// they were shown. Account and room are empty for one that says neither.
  Future<void> closeNotifications(
    bool Function(String account, String room, DateTime shown) when,
  );

  /// Notes whether [account] has push on here. What still arrives for one
  /// that has not is shown without its content, and once none has it on, the
  /// subscription ends. Answers whether it had push on before.
  Future<bool> setAccount(String account, {required bool on});

  /// The public key of the subscription there is now, which is also its
  /// pushkey. Null when the browser has dropped it.
  Future<String?> currentKey();

  /// Ends the subscription, and with it the pushes of every account. Other
  /// pages of the app hear of it ([ended]). Should it fail, the next
  /// [subscribe] ends it first, or [finishEnding].
  Future<void> unsubscribe();

  /// Asks [needless] whether the subscription can stay though [account] has
  /// left, and answers the same. Should the page close before it knows, the
  /// next start ends the subscription ([finishEnding]).
  Future<bool> maySubscriptionStay(
    String account,
    Future<bool> Function() needless,
  );

  /// For the start: does what [unsubscribe] could not, or what a page closed
  /// over ([maySubscriptionStay]). Answers whether a subscription ended.
  Future<bool> finishEnding();

  /// Fires when another page has ended or replaced the subscription.
  Stream<void> get ended;

  /// Whether the homeserver may still have a pusher for [account], though it
  /// has push off here. Kept outside the account's own values, which go with
  /// its tab or its sign-out.
  bool isLeftBehind(String account);
  void setLeftBehind(String account, bool value);

  /// Whether the session worker deleted [database] though its session goes
  /// on at the homeserver, its token having run out. Answers so once.
  Future<bool> takeExpired(String database);

  /// Whether the person is looking at the page: in view, and on a computer
  /// the window they work in.
  bool get inFront;

  /// The account this page has open, for the worker to find the right page
  /// for a click.
  set openAccount(String account);

  /// For a page that only shows a notice instead of the app: the worker opens
  /// another one for a click.
  void takesNoClicks();

  /// When this page was opened.
  DateTime get pageBegan;

  /// What [account] adds to the number on the app's icon, if it has push on.
  void setBadge(String account, int count);

  /// The notification clicked last, once: null when there is none new, or
  /// when [mine] leaves it to another page.
  Future<PushClick?> takeClick(Future<bool> Function(PushClick click) mine);

  /// Fires when a notification was shown or clicked while the page is open,
  /// when the page comes back into view and when the permission changes.
  Stream<void> get wakes;
}

/// None on the desktop.
PushBrowser? browserPush() => null;
