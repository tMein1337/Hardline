// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../../core/matrix/hardline_client.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/util/display_name.dart';
import '../../l10n/l10n.dart';
import '../../theme/app_layout.dart';
import '../chat/chat_prefs.dart';
import '../people/own_status.dart';
import '../phone/phone_shell.dart';
import '../rooms/join_requests.dart';
import '../spaces/space_summary.dart';
import '../shell/selection_providers.dart';
import '../shell/split_view.dart';
import '../shell/chat_windows.dart';
import '../shell/window_return.dart';
import 'desktop_notifications.dart';
import 'notification_content.dart';
import 'notification_rules.dart';
import 'quiet_hours.dart';

/// Where notifications are shown. Overridden in tests.
final notificationSinkProvider = Provider<NotificationSink>((ref) {
  return DesktopNotifications(
    onOpen: (payload) {
      if (parseJoinRequestsPayload(payload) case final roomId?) {
        openJoinRequests(ref, roomId);
        final windows = ref.read(chatWindowsProvider.notifier);
        if (ref.read(chatWindowsProvider).isNotEmpty) windows.showMain();
        return;
      }
      final target = parseNotificationPayload(payload);
      if (target == null) return;
      // A room in a window of its own is read there.
      final windows = ref.read(chatWindowsProvider.notifier);
      if (windows.entryFor(target.roomId) case final entry?) {
        windows.show(entry.viewId);
        return;
      }
      _openRoom(ref, target.roomId);
      ref.read(windowReturnProvider).write(target.roomId);
      // A chat window may be over the main window, and by the time the
      // notification is clicked it is no longer the one in front.
      if (ref.read(chatWindowsProvider).isNotEmpty) windows.showMain();
    },
  );
});

/// Whether the window is in front. On the desktop `resumed` means focused:
/// Flutter reports `inactive` as soon as another window takes focus.
final appFocusedProvider = Provider<bool Function()>(
  (ref) =>
      () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
);

/// Selects [roomId] and the space that holds it — the same two selections
/// `openRoom` in `activity_navigation.dart` makes, from a provider rather than
/// a widget.
void _openRoom(Ref ref, String roomId) {
  final spaceId = placeOfRoom(ref.read(clientProvider), roomId);
  ref.read(splitViewProvider.notifier).open(spaceId: spaceId, roomId: roomId);
}

/// Goes to where a request to join [roomId] is answered: the overview of that
/// space, or of the one the room is in. Without one, that is Home.
void openJoinRequests(Ref ref, String roomId) {
  final client = ref.read(clientProvider);
  ref.read(openedJoinRequestProvider.notifier).open(roomId);
  final isSpace = client.getRoomById(roomId)?.isSpace ?? false;
  // A phone has a page of its own for the overview of a space, and requests
  // for all of them on Home.
  final phone = ref.read(phoneLayoutActiveProvider);
  final place = phone
      ? kHomeSpaceId
      : isSpace
      ? roomId
      : placeOfRoom(client, roomId);
  // Closes what covers the window, as opening a room does.
  ref.read(roomsOpenedProvider.notifier).add();
  ref.read(splitViewProvider.notifier)
    ..showPlace(place == kOtherRoomsId ? kHomeSpaceId : place)
    ..showOverview();
  if (phone) ref.read(phoneTabProvider.notifier).show(PhoneTab.home);
}

/// Whether a message in [roomId] deserves a notification right now.
///
/// The homeserver's push rules have already been applied by the time an event
/// gets here (it arrived through `Client.onNotification`), so muted rooms and
/// "mentions only" are settled. What is left is the user's own switch, and
/// not interrupting somebody who is already reading the room.
bool shouldNotify({
  required String roomId,
  required ChatPrefsState prefs,
  required bool appFocused,
  required Set<String> openRoomIds,
  bool doNotDisturb = false,
}) {
  if (!prefs.notify) return false;
  // Matrix has no "do not disturb"; this is the part of it that is ours.
  if (doNotDisturb) return false;
  if (appFocused && openRoomIds.contains(roomId)) return false;
  return true;
}

/// Raises a desktop notification for each event the push rules say should
/// notify, and withdraws it again once the room has been read — here or on
/// another device.
///
/// Built from `BackgroundWorkers`, so it runs from the first sync whether or
/// not any particular screen is open.
final messageNotificationsProvider = Provider<void>((ref) {
  final client = ref.watch(clientProvider);
  final sink = ref.watch(notificationSinkProvider);
  final focused = ref.watch(appFocusedProvider);

  /// Rooms with a notification showing, so a sync can withdraw the ones that
  /// were read elsewhere without asking the platform for every room.
  final showing = <String>{};

  /// The same for requests to join, with who asked. It names the last of them.
  final showingRequests = <String, List<Knock>>{};

  // Quiet hours count even where they left the status alone ("Appear
  // offline").
  bool wantsQuiet() =>
      ref.read(ownStatusProvider).kind == StatusKind.doNotDisturb ||
      quietHoursActive(ref);

  void onEvent(Event event) {
    final roomId = event.roomId;
    if (roomId == null || event.senderId == client.userID) return;
    final prefs = ref.read(chatPrefsProvider);
    if (!shouldNotify(
      roomId: roomId,
      prefs: prefs,
      appFocused: focused(),
      openRoomIds: ref.read(roomsInFrontProvider),
      doNotDisturb: wantsQuiet(),
    )) {
      return;
    }
    final content = describeNotification(
      event,
      preview: prefs.notificationPreview,
    );
    if (content == null) return;
    showing.add(roomId);
    unawaited(sink.show(content));
  }

  void withdraw(String roomId) {
    if (!showing.remove(roomId)) return;
    unawaited(sink.cancelRoom(roomId));
  }

  // No push rule is about requests to join, so these do not come with the
  // events above.
  void showRequest(String roomId, Room room, Knock knock) => unawaited(
    sink.show(
      NotificationContent(
        roomId: roomId,
        title: displaySafeName(room.shownName(), fallback: roomId),
        body: l10n.nameWantsToJoin(knock.name),
        isJoinRequest: true,
      ),
    ),
  );

  bool mayShow(String roomId, Room room, Knock knock) =>
      canAnswerRequests(room) &&
      !client.ignoredUsers.contains(knock.userId) &&
      !client.allPushNotificationsMuted &&
      ref.read(roomNotifyLevelProvider(roomId)) != RoomNotifyLevel.off &&
      shouldNotify(
        roomId: roomId,
        prefs: ref.read(chatPrefsProvider),
        appFocused: focused(),
        // The chat does not show them.
        openRoomIds: const {},
        doNotDisturb: wantsQuiet(),
      );

  void onRequest((String, Knock) request) {
    final (roomId, knock) = request;
    final room = client.getRoomById(roomId);
    if (room == null || !mayShow(roomId, room, knock)) return;
    showingRequests[roomId] = [
      for (final other in showingRequests[roomId] ?? const <Knock>[])
        if (other.userId != knock.userId) other,
      knock,
    ];
    showRequest(roomId, room, knock);
  }

  final requests = ref
      .watch(joinRequestLogProvider.notifier)
      .arrivals
      .listen(onRequest);
  // Answered here or by somebody else.
  ref.listen(joinRequestLogProvider, (_, knocks) {
    for (final MapEntry(key: roomId, value: asked) in [
      ...showingRequests.entries,
    ]) {
      final waiting = <Knock>[
        for (final knock in asked)
          if (knocks[roomId]?.containsKey(knock.userId) ?? false) knock,
      ];
      final room = client.getRoomById(roomId);
      final renamed =
          waiting.isNotEmpty && waiting.last.userId != asked.last.userId;
      if (waiting.isEmpty ||
          room == null ||
          // Not while this is being looked at, or answered right here.
          (renamed && (focused() || !mayShow(roomId, room, waiting.last)))) {
        showingRequests.remove(roomId);
        unawaited(sink.cancelRoom(joinRequestsKey(roomId)));
        continue;
      }
      showingRequests[roomId] = waiting;
      if (renamed) {
        // Whoever it named is gone, and it hid that others wait.
        showRequest(roomId, room, waiting.last);
      }
    }
  });

  final events = client.onNotification.stream.listen(onEvent);
  final syncs = client.onSync.stream.listen((_) {
    for (final roomId in [...showing]) {
      final room = roomToShow(client, roomId);
      if (room == null ||
          (room.notificationCount == 0 &&
              room.membership != Membership.invite)) {
        withdraw(roomId);
      }
    }
  });

  // Opening the room is reading it.
  ref.listen(roomsInFrontProvider, (_, roomIds) {
    roomIds.forEach(withdraw);
  });

  ref.onDispose(() {
    unawaited(requests.cancel());
    unawaited(events.cancel());
    unawaited(syncs.cancel());
  });
});
