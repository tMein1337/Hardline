// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../search/search_card.dart';
import '../search/search_prefs.dart';
import '../search/search_query.dart';
import 'recent_rooms.dart';
import 'room_navigation.dart';
import 'chat_windows.dart';
import '../chat/composer_target.dart';
import '../chat/jump_answer.dart';
import '../chat/threads/open_thread.dart';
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

class _AppShortcutsState extends ConsumerState<AppShortcuts> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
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
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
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
    ref.listen(visibleRoomIdsProvider, (before, now) {
      for (final roomId in (before ?? const <String>{}).difference(now)) {
        answerIn(ref, roomId, null);
        if (ref.read(openThreadsProvider)[roomId] case final thread?) {
          answerIn(
            ref,
            composerScopeKey(roomId, threadRootId: thread.rootId),
            null,
          );
        }
      }
    });
    ref.listen(selectedRoomIdProvider, (_, roomId) {
      if (roomId != null) ref.read(recentRoomsProvider.notifier).visit(roomId);
    });
    return widget.child;
  }
}
