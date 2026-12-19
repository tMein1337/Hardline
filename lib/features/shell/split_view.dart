// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../l10n/l10n.dart';
import '../../theme/app_layout.dart';
import '../rooms/room_list_provider.dart';
import 'chat_windows.dart';
import 'selection_providers.dart';

/// A second chat beside the first, in the same window.
///
/// The first pane is the one there always was: it follows the spaces and the
/// room list, one room per space ([selectedRoomIdProvider]). The second holds
/// one room of its own, whichever space is selected, until it is closed.
///
/// One of the two has the focus — the one last clicked into. The room list
/// opens rooms there, and everything that is about "the open room" rather than
/// about a particular pane (the side card, room search, the media tab) follows
/// it through [activeRoomIdProvider].
///
/// A chat can also go into a window of its own (`chat_windows.dart`); that is
/// a separate list, and a pane showing that room shows a note instead.
@immutable
class SplitViewState {
  const SplitViewState({this.roomId, this.secondFocused = false});

  /// The room in the second pane, or null while there is none.
  final String? roomId;

  /// Whether the second pane has the focus. Meaningless without [roomId].
  final bool secondFocused;

  bool get isOpen => roomId != null;

  @override
  bool operator ==(Object other) =>
      other is SplitViewState &&
      other.roomId == roomId &&
      other.secondFocused == secondFocused;

  @override
  int get hashCode => Object.hash(roomId, secondFocused);
}

class SplitView extends Notifier<SplitViewState> {
  @override
  SplitViewState build() {
    // Another account's rooms are not this one's.
    ref.watch(clientProvider);
    // The first pane moved onto the room the second shows (from a
    // notification, say, or the activity page): one room twice is no use, so
    // the second pane gives way.
    ref.listen(selectedRoomIdProvider, (_, roomId) {
      if (roomId != null && roomId == state.roomId) close();
    });
    return const SplitViewState();
  }

  /// Shows [roomId] in the second pane and gives it the focus.
  ///
  /// When the first pane already shows it there is nothing to put beside it,
  /// so the first pane just takes the focus.
  void openBeside(String roomId) {
    if (roomId == ref.read(selectedRoomIdProvider)) {
      focus(second: false);
      return;
    }
    state = SplitViewState(roomId: roomId, secondFocused: true);
  }

  void close() => state = const SplitViewState();

  void focus({required bool second}) {
    if (!state.isOpen || state.secondFocused == second) return;
    state = SplitViewState(roomId: state.roomId, secondFocused: second);
  }

  /// The two panes trade places, focus included.
  void swap({required String spaceId}) {
    final first = ref.read(selectedRoomIdProvider);
    final second = state.roomId;
    if (first == null || second == null) return;
    state = SplitViewState(roomId: first, secondFocused: !state.secondFocused);
    ref
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: spaceId, roomId: second);
  }

  /// A room picked in the room list: into the pane that has the focus, or,
  /// when one of the two already shows it, just over to that one.
  void openFromList({required String spaceId, required String roomId}) {
    if (state.isOpen) {
      if (roomId == state.roomId) return focus(second: true);
      if (roomId == ref.read(selectedRoomIdProvider)) {
        return focus(second: false);
      }
      if (state.secondFocused) {
        state = SplitViewState(roomId: roomId, secondFocused: true);
        return;
      }
    }
    ref
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: spaceId, roomId: roomId);
  }
}

final splitViewProvider = NotifierProvider<SplitView, SplitViewState>(
  SplitView.new,
);

/// The room in the pane that has the focus: the one the side card, room
/// search and the media tab are about.
final activeRoomIdProvider = Provider<String?>((ref) {
  final split = ref.watch(splitViewProvider);
  // The phone layout shows one chat; a split left from a wider window is
  // not on screen there.
  final phone = ref.watch(phoneLayoutActiveProvider);
  if (!phone && split.isOpen && split.secondFocused) return split.roomId;
  return ref.watch(selectedRoomIdProvider);
});

/// Every room on screen in the main window right now: one or two. Chat
/// windows have their own (`roomsInFrontProvider` in `chat_windows.dart`).
final visibleRoomIdsProvider = Provider<Set<String>>((ref) {
  final first = ref.watch(selectedRoomIdProvider);
  if (ref.watch(phoneLayoutActiveProvider)) return {?first};
  final second = ref.watch(splitViewProvider).roomId;
  return {?first, ?second};
});

/// Whether a click on a room should open it beside the current chat rather
/// than in place of it: Ctrl-click, or Cmd-click on macOS.
bool opensBeside() {
  final keyboard = HardwareKeyboard.instance;
  return defaultTargetPlatform == TargetPlatform.macOS
      ? keyboard.isMetaPressed
      : keyboard.isControlPressed;
}

/// The modifier of [opensBeside], as a shortcut hint writes it.
String get besideKeyLabel =>
    defaultTargetPlatform == TargetPlatform.macOS ? '⌘' : '${l10n.ctrl}+';

/// What a click on a room in a list does: brings its window forward when it
/// has one, in a window of its own with Shift ([opensInWindow]), beside the chat with Ctrl ([opensBeside]), otherwise in
/// the pane that has the focus.
void pickRoomFromList(
  WidgetRef ref, {
  required String spaceId,
  required String roomId,
}) {
  final windows = ref.read(chatWindowsProvider.notifier);
  // A room in a window of its own: that window comes forward.
  if (windows.entryFor(roomId) case final entry?) {
    windows.show(entry.viewId);
    return;
  }
  // Where there are no chat windows (macOS), beside the current chat.
  if (opensInWindow() && !kIsWeb) {
    final name = ref.read(roomHeaderProvider(roomId))?.name ?? roomId;
    windows.open(roomId, roomName: name);
    return;
  }
  final split = ref.read(splitViewProvider.notifier);
  if (opensBeside()) return split.openBeside(roomId);
  split.openFromList(spaceId: spaceId, roomId: roomId);
}
