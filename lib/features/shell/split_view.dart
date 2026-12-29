// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../l10n/l10n.dart';
import '../../theme/app_layout.dart';
import '../people/starting_chats.dart';
import '../rooms/room_list_provider.dart';
import '../spaces/space_summary.dart';
import 'chat_windows.dart';
import 'floating/dock_entries_provider.dart';
import 'selection_providers.dart';

/// A second chat beside the first, in the same window.
///
/// The first pane is the one there always was: it follows the spaces and the
/// room list, one room per space ([selectedRoomIdProvider]). The second holds
/// one room of its own, whichever space is selected, until it is closed.
///
/// The room list only ever opens rooms in the first pane, so the second is
/// where a chat stays put. A chat gets there from the list ([openBeside]) or
/// by its header, dragged over (`pane_drag.dart`).
///
/// One of the two has the focus — the one last clicked into. Everything that
/// is about "the open room" rather than about a particular pane (the side
/// card, room search, the media tab) follows it through
/// [activeRoomIdProvider].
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
    // The first pane moved onto the room the second shows without going
    // through [open]: one room twice is no use, and the second pane stays
    // until it is closed, so the first shows the overview.
    ref.listen(selectedRoomIdProvider, (_, roomId) {
      if (roomId == null || roomId != state.roomId) return;
      // After the change that led here: it is still being told to others.
      scheduleMicrotask(() {
        if (!ref.mounted || roomId != state.roomId) return;
        if (roomId != ref.read(selectedRoomIdProvider)) return;
        // A phone shows only the first; the split is a wider window's.
        if (ref.read(phoneLayoutActiveProvider)) return close();
        _clearFirst();
        focus(second: true);
      });
    });
    // The window got as narrow as a phone, which shows only the first pane:
    // with nothing open there, the second's chat takes its place.
    ref.listen(phoneLayoutActiveProvider, (_, phone) {
      if (!phone) return;
      scheduleMicrotask(() {
        if (!ref.mounted || !ref.read(phoneLayoutActiveProvider)) return;
        if (ref.read(selectedRoomIdProvider) == null) moveToFirst();
      });
    });
    return const SplitViewState();
  }

  /// Shows [roomId] in the second pane and gives it the focus.
  ///
  /// When the first pane shows it, it moves over: the first pane gets the
  /// room that was in the second, or the overview when there was none.
  void openBeside(String roomId) {
    roomId = _standIn(roomId) ?? roomId;
    final wasFirst = roomId == ref.read(selectedRoomIdProvider);
    if (wasFirst && ref.read(phoneLayoutActiveProvider)) return;
    final before = state.roomId;
    _setSecond(roomId, focused: true);
    if (wasFirst && before != null) _selectFirst(before);
  }

  void _setSecond(String roomId, {required bool focused}) {
    _focused++;
    state = SplitViewState(roomId: roomId, secondFocused: focused);
    ref.read(selectedRoomIdsProvider.notifier).forget(roomId);
  }

  /// Moves the second pane's room into the first, which closes the second.
  void moveToFirst() {
    final roomId = state.roomId;
    if (roomId == null) return;
    close();
    _selectFirst(roomId);
  }

  /// Opens [roomId] from anywhere else, such as a link or a notification: as
  /// [openFromList], and with the list of [spaceId] beside it.
  void open({
    required String spaceId,
    required String roomId,
    bool takeFocus = true,
  }) {
    if (_standIn(roomId) case final id?) {
      return open(spaceId: kHomeSpaceId, roomId: id, takeFocus: takeFocus);
    }
    if (showIfSecond(roomId, takeFocus: takeFocus)) return;
    ref.read(selectedSpaceIdProvider.notifier).select(spaceId);
    openFromList(spaceId: spaceId, roomId: roomId, takeFocus: takeFocus);
  }

  /// What stands for [roomId] while its direct chat is still being made.
  String? _standIn(String roomId) =>
      ref.read(startingRoomsProvider)[roomId]?.id;

  /// When [roomId] is the one in the second pane, gives that the focus and
  /// answers true: whoever wanted to open it has nothing left to do.
  bool showIfSecond(String roomId, {bool takeFocus = true}) {
    if (roomId != state.roomId || ref.read(phoneLayoutActiveProvider)) {
      return false;
    }
    if (takeFocus) focus(second: true);
    ref.read(roomsOpenedProvider.notifier).add();
    return true;
  }

  /// Selects [roomId] under an entry that lists it: the open one if it does,
  /// or the list beside the chat would not be the one the chat is in.
  void _selectFirst(String roomId) {
    var spaceId = ref.read(selectedSpaceIdProvider);
    final listed = ref.read(floatingRoomListProvider(spaceId)).items;
    if (!listed.any((room) => room.id == roomId)) {
      spaceId = placeOfRoom(ref.read(clientProvider), roomId);
      ref.read(selectedSpaceIdProvider.notifier).select(spaceId);
    }
    ref
        .read(selectedRoomIdsProvider.notifier)
        .move(spaceId: spaceId, roomId: roomId);
  }

  /// Shows the entry [spaceId] of the dock in the first pane, which the side
  /// card is then about. For [takeFocus] see [openFromList].
  void showPlace(String spaceId, {bool takeFocus = true}) {
    ref.read(selectedSpaceIdProvider.notifier).select(spaceId);
    if (takeFocus) focus(second: false);
  }

  /// Shows the overview of the entry that is open in the first pane.
  void showOverview() {
    _clearFirst();
    focus(second: false);
  }

  void _clearFirst() => ref
      .read(selectedRoomIdsProvider.notifier)
      .clear(ref.read(selectedSpaceIdProvider));

  void close() => state = const SplitViewState();

  /// Puts [to] in the pane that shows [from], or closes that when there is
  /// nothing to put there or the first pane shows it. The focus stays where it
  /// is.
  void replace(String from, String? to) {
    final selected = ref.read(selectedRoomIdsProvider.notifier);
    if (state.roomId == from) {
      if (to == null || to == ref.read(selectedRoomIdProvider)) {
        close();
      } else {
        state = SplitViewState(roomId: to, secondFocused: state.secondFocused);
        selected.forget(to);
      }
    }
    selected.replace(from, to);
  }

  /// How often a pane was given the focus, also when it had it.
  int _focused = 0;

  /// For what opens a room only after a wait. Call it before the wait; the
  /// answer says afterwards whether the room may take the focus: not when
  /// somebody has gone to a pane since, and may be typing there.
  bool Function() untouched() {
    final before = _focused;
    return () => _focused == before;
  }

  void focus({required bool second}) {
    _focused++;
    if (!state.isOpen || state.secondFocused == second) return;
    state = SplitViewState(roomId: state.roomId, secondFocused: second);
  }

  /// The two panes trade places, focus included. With only the overview in
  /// the first, the second pane's room just moves there.
  void swap() {
    final first = ref.read(selectedRoomIdProvider);
    final second = state.roomId;
    if (second == null) return;
    if (first == null) return moveToFirst();
    _setSecond(first, focused: !state.secondFocused);
    _selectFirst(second);
  }

  /// A room picked in the room list: into the first pane, whichever has the
  /// focus, or, when the second already shows it, just over to that one.
  ///
  /// Without [takeFocus] the focus stays where it is, see [untouched].
  void openFromList({
    required String spaceId,
    required String roomId,
    bool takeFocus = true,
  }) {
    roomId = _standIn(roomId) ?? roomId;
    if (showIfSecond(roomId, takeFocus: takeFocus)) return;
    if (takeFocus) focus(second: false);
    ref
        .read(selectedRoomIdsProvider.notifier)
        .select(spaceId: spaceId, roomId: roomId);
  }
}

final splitViewProvider = NotifierProvider<SplitView, SplitViewState>(
  SplitView.new,
);

/// Around each of two chats side by side: whether it is the active one.
class SplitPaneScope extends InheritedWidget {
  const SplitPaneScope({super.key, required this.active, required super.child});

  final bool active;

  /// Whether [context] is in the pane that somebody has left for the other.
  /// False outside the panes, as in the side card.
  static bool leftBehind(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SplitPaneScope>()?.active == false;

  @override
  bool updateShouldNotify(SplitPaneScope old) => active != old.active;
}

/// The room in the pane that has the focus: the one the side card, room
/// search and the media tab are about. Null for a chat that is still being
/// made: there is no room yet for them to be about.
final activeRoomIdProvider = Provider<String?>((ref) {
  final roomId = ref.watch(activeChatIdProvider);
  return isStartingChat(roomId) ? null : roomId;
});

/// The same, with the stand-in id of a chat still being made.
final activeChatIdProvider = Provider<String?>((ref) {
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
/// has one, in a window of its own with Shift ([opensInWindow]), beside the
/// chat with Ctrl ([opensBeside]), otherwise in the first pane.
void pickRoomFromList(
  WidgetRef ref, {
  required String spaceId,
  required String roomId,
}) {
  if (openAside(ref, roomId)) return;
  ref
      .read(splitViewProvider.notifier)
      .openFromList(spaceId: spaceId, roomId: roomId);
}

/// The part of [pickRoomFromList] that leaves the first pane alone. Answers
/// whether it was that kind of click.
bool openAside(WidgetRef ref, String roomId) {
  final windows = ref.read(chatWindowsProvider.notifier);
  // A room in a window of its own: that window comes forward.
  if (windows.entryFor(roomId) case final entry?) {
    windows.show(entry.viewId);
    return true;
  }
  // Where there are no chat windows (macOS), beside the current chat.
  if (opensInWindow() && !kIsWeb) {
    final name = ref.read(roomHeaderProvider(roomId))?.name ?? roomId;
    windows.open(roomId, roomName: name);
    return true;
  }
  if (!opensBeside()) return false;
  ref.read(splitViewProvider.notifier).openBeside(roomId);
  return true;
}
