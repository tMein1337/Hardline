// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../hotkeys/hotkey.dart';
import '../hotkeys/hotkey_keys.dart';
import '../../l10n/l10n.dart';
import '../../theme/app_layout.dart';

/// Whether new messages are added to the search index on this computer.
///
/// On by default: without it, encrypted rooms cannot be searched at all,
/// because the homeserver only ever sees ciphertext. Switching it off stops
/// indexing; what is already indexed stays until "Delete index".
///
/// Off for anyone coming from the removed column layout, which had no search
/// and so never wrote message text to disk: they did not choose the index,
/// so it waits until they switch it on.
class SearchIndexEnabled extends Notifier<bool> {
  static const _key = 'search_index_v1';

  @override
  bool build() {
    final prefs = ref.watch(prefsProvider);
    if (prefs.getBool(_key) case final stored?) return stored;
    if (prefs.getString(kLayoutPrefsKey) == kRemovedLegacyLayout) {
      // Written down, so it stays off once they pick another layout.
      unawaited(prefs.setBool(_key, false));
      return false;
    }
    return true;
  }

  void set(bool enabled) {
    state = enabled;
    ref.read(prefsProvider).setBool(_key, enabled);
  }
}

final searchIndexEnabledProvider = NotifierProvider<SearchIndexEnabled, bool>(
  SearchIndexEnabled.new,
);

/// Chords that only work while Hardline is in front.
///
/// Not registered with the system, unlike `HotkeyAction`: they are read from
/// the app's own key events, so they never take a chord away from another
/// program.
enum AppHotkey {
  searchEverywhere,
  searchRoom,
  previousRoom,
  nextRoom,
  previousUnread,
  nextUnread,
  shortcuts;

  const AppHotkey();

  String get label => switch (this) {
    AppHotkey.searchEverywhere => l10n.searchEverywhere,
    AppHotkey.searchRoom => l10n.searchRoom,
    AppHotkey.previousRoom => l10n.previousRoom,
    AppHotkey.nextRoom => l10n.nextRoom,
    AppHotkey.previousUnread => l10n.previousUnreadRoom,
    AppHotkey.nextUnread => l10n.nextUnreadRoom,
    AppHotkey.shortcuts => l10n.keyboardShortcuts,
  };

  /// Ctrl+K, Ctrl+F, Alt+↑/↓, Alt+Shift+↑/↓ and Ctrl+/.
  Hotkey get defaultChord => switch (this) {
    AppHotkey.searchEverywhere => const Hotkey(
      modifiers: HotkeyModifier.control,
      key: 0x4B,
    ),
    AppHotkey.searchRoom => const Hotkey(
      modifiers: HotkeyModifier.control,
      key: 0x46,
    ),
    AppHotkey.previousRoom => const Hotkey(
      modifiers: HotkeyModifier.alt,
      key: kVkUp,
    ),
    AppHotkey.nextRoom => const Hotkey(
      modifiers: HotkeyModifier.alt,
      key: kVkDown,
    ),
    AppHotkey.previousUnread => const Hotkey(
      modifiers: HotkeyModifier.alt | HotkeyModifier.shift,
      key: kVkUp,
    ),
    AppHotkey.nextUnread => const Hotkey(
      modifiers: HotkeyModifier.alt | HotkeyModifier.shift,
      key: kVkDown,
    ),
    AppHotkey.shortcuts => const Hotkey(
      modifiers: HotkeyModifier.control,
      key: kVkSlash,
    ),
  };
}

class AppHotkeys extends Notifier<Map<AppHotkey, Hotkey>> {
  static const _key = 'app_hotkeys_v1';

  @override
  Map<AppHotkey, Hotkey> build() {
    final stored = <String, Object?>{};
    final raw = ref.watch(prefsProvider).getString(_key);
    if (raw != null) {
      try {
        stored.addAll((jsonDecode(raw) as Map).cast<String, Object?>());
      } on FormatException {
        // A broken value is the same as none.
      } on TypeError {
        // Likewise.
      }
    }
    return {
      for (final action in AppHotkey.values)
        action: switch (stored[action.name]) {
          final Map<dynamic, dynamic> json => Hotkey.fromJson(
            json.cast<String, Object?>(),
          ),
          _ => action.defaultChord,
        },
    };
  }

  void set(AppHotkey action, Hotkey hotkey) {
    state = {...state, action: hotkey};
    ref
        .read(prefsProvider)
        .setString(
          _key,
          jsonEncode({
            for (final entry in state.entries)
              entry.key.name: entry.value.toJson(),
          }),
        );
  }
}

final appHotkeysProvider = NotifierProvider<AppHotkeys, Map<AppHotkey, Hotkey>>(
  AppHotkeys.new,
);

/// Which in-app chord [event] presses, if any.
///
/// On macOS Command counts as Ctrl, so Cmd+K does what Ctrl+K does elsewhere.
AppHotkey? appHotkeyFor(
  KeyEvent event,
  Map<AppHotkey, Hotkey> bindings,
  Set<LogicalKeyboardKey> pressed,
) {
  if (event is! KeyDownEvent) return null;
  final key = appVirtualKeyFor(event.logicalKey);
  if (key == null) return null;
  final modifiers = _appModifiersFrom(pressed);
  AppHotkey? boundTo(int key, int modifiers) =>
      _boundTo(bindings, Hotkey(modifiers: modifiers, key: key));

  return boundTo(key, modifiers) ??
      // Many layouts, the German one among them, have the slash on Shift+7.
      // Shift is then how it is typed rather than part of the chord. The
      // desktop reports the 7, a browser the slash. Only when nothing is
      // bound to the keys as pressed.
      (modifiers & HotkeyModifier.shift != 0 && (key == 0x37 || key == kVkSlash)
          ? boundTo(kVkSlash, modifiers & ~HotkeyModifier.shift)
          : null);
}

/// Which in-app chord a press of the mouse [buttons] is, if any.
AppHotkey? appMouseHotkeyFor(
  int buttons,
  Map<AppHotkey, Hotkey> bindings,
  Set<LogicalKeyboardKey> pressed,
) => switch (mouseHotkeyFor(buttons, _appModifiersFrom(pressed))) {
  final Hotkey chord => _boundTo(bindings, chord),
  null => null,
};

AppHotkey? _boundTo(Map<AppHotkey, Hotkey> bindings, Hotkey chord) =>
    bindings.entries.where((entry) => entry.value == chord).firstOrNull?.key;

int _appModifiersFrom(Set<LogicalKeyboardKey> pressed) {
  final modifiers = modifiersFrom(pressed);
  final command =
      !kIsWeb &&
      Platform.isMacOS &&
      (pressed.contains(LogicalKeyboardKey.metaLeft) ||
          pressed.contains(LogicalKeyboardKey.metaRight));
  return command ? modifiers | HotkeyModifier.control : modifiers;
}
