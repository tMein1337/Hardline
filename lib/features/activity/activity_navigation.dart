// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// "Take me there" — the point of the activity summary.
///
/// These live here rather than in the rows because opening a room is two
/// selections that must happen together, and a row that got only one of them
/// right would leave the user looking at the correct channel list with the
/// wrong channel open, or vice versa.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../core/providers/injected_providers.dart';
import '../chat/highlight_provider.dart';
import '../people/starting_chats.dart';
import '../shell/chat_windows.dart';
import '../shell/selection_providers.dart';
import '../shell/split_view.dart';
import '../voice/call_view_provider.dart';
import '../voice/join_voice_action.dart';
import '../voice/voice_joinability.dart';

/// Selects [roomId], switching the rail to whichever space holds it first,
/// or brings its window forward when it has one of its own.
///
/// The room list is keyed by space, so selecting a room without selecting its
/// space leaves the selection pointing at a tile that is not in the column.
void openRoom(WidgetRef ref, String roomId) => _openRoom(ref.read, roomId);

/// [openRoom] for code that runs on after the widget that started it is gone,
/// such as an action from a context card that has since closed.
///
/// [spaceId] is where it is listed, for a room sync may not have brought yet.
/// For [takeFocus] see [SplitView.openFromList].
void openRoomIn(
  ProviderContainer providers,
  String roomId, {
  String? spaceId,
  bool takeFocus = true,
}) =>
    _openRoom(providers.read, roomId, listedIn: spaceId, takeFocus: takeFocus);

void _openRoom(
  T Function<T>(ProviderListenable<T>) read,
  String roomId, {
  String? listedIn,
  bool takeFocus = true,
}) {
  if (read(startingRoomsProvider)[roomId] case final chat?) {
    return _openRoom(read, chat.id, takeFocus: takeFocus);
  }
  // A room in a window of its own is read there; the main window keeps what
  // it shows.
  final windows = read(chatWindowsProvider.notifier);
  if (windows.entryFor(roomId) case final entry?) {
    windows.show(entry.viewId);
    return;
  }
  // Asked for from a chat window (a link in it, say): the main window, which
  // shows the room, comes forward.
  windows.showMainIfBehind();
  final spaceId = listedIn ?? placeOfRoom(read(clientProvider), roomId);
  read(
    splitViewProvider.notifier,
  ).open(spaceId: spaceId, roomId: roomId, takeFocus: takeFocus);
}

/// Opens the room of the call we are in, showing the call rather than the
/// chat.
void openCall(WidgetRef ref, String roomId) {
  ref.read(timelinePreferredProvider.notifier).showCall();
  openRoom(ref, roomId);
}

/// Opens the room and joins its call.
///
/// Goes through `joinVoiceCall` rather than the controller directly, so the
/// power-level consent step comes with it — that dialog exists because joining
/// can permanently change a room for everyone in it, and a second entry point
/// that skipped it would be the one people found.
Future<void> joinFromActivity(
  BuildContext context,
  WidgetRef ref,
  String roomId,
  VoiceJoinability joinability,
) async {
  openRoom(ref, roomId);
  await joinVoiceCall(context, roomId, joinability);
}

/// Opens the room and asks the message list to scroll to [eventId] and mark it.
///
/// The request outlives this call: selecting the room rebuilds the chat panel,
/// so the list that has to act on it does not exist yet.
///
/// With [answer] the composer is set up to reply to the message on arrival.
void jumpToMessage(
  WidgetRef ref,
  String roomId,
  String eventId, {
  JumpTarget target = JumpTarget.message,
  bool answer = false,
}) {
  openRoom(ref, roomId);
  ref
      .read(highlightedEventProvider.notifier)
      .request(
        roomId: roomId,
        eventId: eventId,
        target: target,
        answer: answer,
      );
}
