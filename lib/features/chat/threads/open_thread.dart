// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Event;

import '../../shell/chat_window_scope.dart';
import '../../shell/floating/shell_prefs.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/floating/side_call.dart';
import '../composer_target.dart';
import '../jump_answer.dart';
import 'thread_view.dart';
import '../../phone/phone_layout.dart';

/// A thread open in the side card.
@immutable
class OpenThread {
  const OpenThread(this.rootId, {this.serial = 0, this.focus = false});

  final String rootId;

  /// Counts up with every request to open, so asking again for the thread
  /// that is already open still puts the caret in its composer.
  final int serial;

  /// Whether the thread's composer takes the focus when it appears.
  final bool focus;
}

/// The thread open in each room's side card. A room without an entry shows
/// the list of its threads there.
class OpenThreads extends Notifier<Map<String, OpenThread>> {
  @override
  Map<String, OpenThread> build() => const {};

  var _serial = 0;

  void open(String roomId, String rootId, {bool focus = false}) => state = {
    ...state,
    roomId: OpenThread(rootId, serial: ++_serial, focus: focus),
  };

  /// The composer of the thread open in [roomId] has the caret it was opened
  /// for. Shown again later, it does not take it a second time.
  void focusTaken(String roomId, int serial) {
    final open = state[roomId];
    if (open == null || open.serial != serial || !open.focus) return;
    state = {...state, roomId: OpenThread(open.rootId, serial: serial)};
  }

  /// Back to the list of threads.
  void close(String roomId) {
    if (!state.containsKey(roomId)) return;
    state = {...state}..remove(roomId);
  }
}

final openThreadsProvider =
    NotifierProvider<OpenThreads, Map<String, OpenThread>>(OpenThreads.new);

/// Shows the thread under [rootId].
///
/// That is the Threads tab of the side card, which is opened for it. Where
/// there is no side card to use — a chat window, or a call sitting in the side
/// card — the thread opens as a card over the window instead. [focusComposer]
/// is for "Reply in thread", which is a request to type. [overWindow] opens
/// the card over the window in any case, for callers that need the side card
/// to stay as it is. With [answer] the thread's composer replies to that
/// message; without, a reply suggested by an earlier jump ends.
Future<void> openThread(
  BuildContext context,
  WidgetRef ref, {
  required String roomId,
  required String rootId,
  bool focusComposer = false,
  bool overWindow = false,
  Event? answer,
}) async {
  final scope = composerScopeKey(roomId, threadRootId: rootId);
  answerIn(ref, scope, answer);
  final callInSide =
      ref.read(callInSideCardProvider) &&
      ref.read(callControllerProvider).isInCall;
  // A phone has no side card to open it in, and a chat window's would be
  // the main window's: the thread opens on its own.
  if (!overWindow &&
      !callInSide &&
      !isPhoneLayout(context) &&
      !ChatWindowScope.of(context)) {
    // Already there: opening it anew would throw away what is typed in it.
    final shown = ref.read(openThreadsProvider)[roomId]?.rootId == rootId
        ? ref
              .read(liveComposersProvider)
              .all
              .where(
                (c) => c.scope == scope && c.windowViewId == null && !c.closing,
              )
              .firstOrNull
        : null;
    if (shown == null) {
      ref
          .read(openThreadsProvider.notifier)
          .open(roomId, rootId, focus: focusComposer);
    } else if (focusComposer) {
      shown.takeCaret();
    }
    ref.read(sideChatShownProvider.notifier).set(false);
    final prefs = ref.read(shellPrefsProvider.notifier);
    await prefs.showTab(SideTab.threads);
    if (!ref.read(sideCardShownProvider)) await prefs.setSideCard(open: true);
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final size = MediaQuery.sizeOf(dialogContext);
      return Dialog(
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 560,
          height: (size.height * 0.8).clamp(320.0, 900.0),
          child: ThreadView(
            roomId: roomId,
            rootId: rootId,
            autofocus: focusComposer,
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
        ),
      );
    },
  );
}
