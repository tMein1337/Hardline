// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../accounts/account_actions.dart';
import '../phone/phone_layout.dart';
import '../search/search_card.dart';
import '../search/search_prefs.dart';
import '../search/search_query.dart';
import '../voice/call_controller_provider.dart';
import '../voice/floating/pip_card.dart';
import '../voice/floating/side_call.dart';
import 'recent_rooms.dart';
import 'room_navigation.dart';
import 'chat_windows.dart';
import '../chat/jump_answer.dart';
import 'floating/first_start_tour.dart';
import 'selection_providers.dart';
import 'split_view.dart';
import 'shortcuts_overview.dart';

/// The app's own chords (Settings › Hotkeys › In the app), in both layouts.
///
/// Read from [HardwareKeyboard] rather than through `Shortcuts`, so they work
/// wherever the focus is, the composer included. Only while nothing is open
/// on top of the shell, so a dialog or the viewer keeps its own keys.
///
/// Also keeps [recentRoomsProvider], which the search card lists when it
/// opens with nothing typed.
class AppShortcuts extends ConsumerStatefulWidget {
  const AppShortcuts({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppShortcuts> createState() => _AppShortcutsState();
}

/// Every room whose chat is open somewhere: in the main window, in a window
/// of its own, or next to its call.
final _shownRoomIdsProvider = Provider<Set<String>>((ref) {
  final call = ref.watch(callControllerProvider);
  ref.watch(callStatusTickProvider);
  final beside =
      ref.watch(callOnStageProvider) && ref.watch(sideChatShownProvider)
      ? call.roomId
      : null;
  return {
    ...ref.watch(visibleRoomIdsProvider),
    ...ref.watch(roomsInWindowsProvider),
    ?beside,
  };
});

class _AppShortcutsState extends ConsumerState<AppShortcuts> {
  /// The mouse buttons down as of the last pointer event.
  int _buttons = 0;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    // Not during build: the room open at start counts as visited too.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(selectedRoomIdProvider) case final roomId?) {
        ref.read(recentRoomsProvider.notifier).visit(roomId);
      }
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (!mounted) return false;
    final action = appHotkeyFor(
      event,
      ref.read(appHotkeysProvider),
      HardwareKeyboard.instance.logicalKeysPressed,
    );
    if (action == null) return false;
    // The keyboard is the whole engine's, and a chat window is another view
    // of it: a key typed while one is in front is not for this window. Asked
    // of the windows, as the runner reports them, rather than of the focus,
    // which need not follow a click on a title bar into its view.
    if (ref.read(chatWindowsProvider).any((entry) => entry.active)) {
      return false;
    }
    return _run(action);
  }

  /// A chord may end in a mouse button as well, wherever in the window it is
  /// pressed. The press also goes on to what is under the pointer.
  void _onPointer(PointerEvent event) {
    // In a browser the side buttons are Back and Forward, and stay that.
    if (kIsWeb || !mounted || event.kind != PointerDeviceKind.mouse) return;
    // The wheel says nothing about the buttons: its events claim none is down.
    if (event is PointerSignalEvent) return;
    if (event.viewId != View.of(context).viewId) return;
    // A button pressed while another is held is a move, not a down.
    final before = _buttons;
    _buttons = event is PointerCancelEvent ? 0 : event.buttons;
    final action = appMouseHotkeyFor(
      _buttons & ~before,
      ref.read(appHotkeysProvider),
      HardwareKeyboard.instance.logicalKeysPressed,
    );
    if (action != null) _run(action);
  }

  /// Does what [action] says, or returns false when it is not for this window
  /// or not now.
  bool _run(AppHotkey action) {
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    // Signing out: what is under the splash is about to go.
    if (ref.read(accountActionsProvider).busy) return false;
    // Under the first-start tour's mask nothing changes, by keyboard either.
    // The phone layout never shows the tour, even with a step still set.
    // Taken all the same: a browser would run its own Ctrl+K.
    if (ref.read(tourProvider) != null && !isPhoneLayout(context)) {
      return true;
    }
    switch (action) {
      case AppHotkey.searchEverywhere:
      case AppHotkey.searchRoom:
        unawaited(
          showSearchCard(
            context,
            ref,
            scope: action == AppHotkey.searchRoom
                ? SearchScope.room
                : SearchScope.everywhere,
          ),
        );
      case AppHotkey.previousRoom:
        stepToRoom(ref, -1);
      case AppHotkey.nextRoom:
        stepToRoom(ref, 1);
      case AppHotkey.previousUnread:
        stepToUnread(ref, -1);
      case AppHotkey.nextUnread:
        stepToUnread(ref, 1);
      case AppHotkey.shortcuts:
        unawaited(ShortcutsOverview.show(context));
    }
    // Taken even at the end of the list: Alt+↓ in the composer means nothing
    // else, and passing it on would move the caret instead.
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // A reply only a jump suggested ends with leaving the room.
    ref.listen(_shownRoomIdsProvider, (before, now) {
      for (final roomId in (before ?? const <String>{}).difference(now)) {
        // What the composer holds goes with it, but for a stored draft.
        endSuggestions(ref, roomId, rebuilt: true);
      }
    });
    ref.listen(selectedRoomIdProvider, (_, roomId) {
      if (roomId == null || isStartingChat(roomId)) return;
      ref.read(recentRoomsProvider.notifier).visit(roomId);
    });
    return widget.child;
  }
}
