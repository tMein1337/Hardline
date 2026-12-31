// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/matrix/hardline_client.dart';
import '../../core/providers/injected_providers.dart';
import '../people/starting_chats.dart';
import 'chat_prefs.dart';
import 'timeline_controller.dart';

/// Per-room timeline, disposed when the room is closed.
///
/// A plain `Provider` with an explicit `ref.onDispose` rather than
/// `ChangeNotifierProvider`, which Riverpod 3 moved to `legacy.dart`.
///
/// The provider body is synchronous on purpose: `ref.onDispose` is registered
/// before anything awaits, so it can never run against an already-disposed ref.
/// The async part happens in `start()`, which guards its own completion.
final timelineControllerProvider = Provider.family<TimelineController, String>(
  (ref, roomId) {
    // A reaction may still be picked when the room is closed already.
    final container = ref.container;
    final client = ref.watch(clientProvider);
    final me = client.userID;
    final controller = TimelineController(
      client: client,
      roomId: roomId,
      display: ref.read(chatPrefsProvider).display,
      isHeldBack: () => container.read(heldBackRoomsProvider).contains(roomId),
      isOver: () =>
          client.userID != me ||
          !identical(container.read(clientProvider), client),
    );
    // Listened to, not watched: a new setting redraws this timeline rather
    // than throwing it away with its scroll position and loaded history.
    ref.listen(
      chatPrefsProvider.select((prefs) => prefs.display),
      (_, next) => controller.display = next,
    );

    // The room it has is not the client's any more then.
    if (client is HardlineClient) {
      final loadedAnew = client.onLoadedAnew.listen(
        (_) => ref.invalidateSelf(),
      );
      ref.onDispose(() => unawaited(loadedAnew.cancel()));
    }

    ref.onDispose(controller.dispose);
    unawaited(controller.start());

    return controller;
  },
  // Switching rooms tears the old controller down, which is what fires
  // Timeline.cancelSubscriptions().
  isAutoDispose: true,
);
