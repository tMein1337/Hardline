// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../hotkeys/hotkey.dart';
import '../../hotkeys/hotkey_action.dart';
import '../../hotkeys/hotkey_keys.dart';
import '../../hotkeys/hotkeys_controller.dart';
import '../../overlay/overlay_channel.dart';
import '../../search/search_prefs.dart';
import '../../voice/voice_prefs_controller.dart';

/// The three things a mouse button can be bound to.
enum MouseHotkeyKind { system, app, pushToTalk }

/// Names a binding of another kind that the same press of a mouse button
/// would set off too.
///
/// A registered key goes to one taker. A mouse button is only watched, so the
/// system-wide hotkeys, the app's own and push to talk all see the same press.
/// Clashes within one kind are for the rows themselves: there one of the two
/// wins.
String? mouseHotkeyClash(WidgetRef ref, MouseHotkeyKind kind, Hotkey hotkey) {
  final system = ref.watch(hotkeysProvider);
  final app = ref.watch(appHotkeysProvider);
  final talk = ref.watch(
    voicePrefsProvider.select((p) => p.pushToTalkActive ? p.pushToTalkKey : 0),
  );
  if (!isMouseHotkey(hotkey)) return null;

  if (kind != MouseHotkeyKind.pushToTalk && talk == hotkey.key) {
    return l10n.sameLabel(l10n.pushToTalk);
  }
  if (kind != MouseHotkeyKind.system && OverlayChannel.hasGlobalHotkeys) {
    for (final action in HotkeyAction.values) {
      final other = system[action];
      if (other == null || other.key != hotkey.key) continue;
      if (kind == MouseHotkeyKind.pushToTalk ||
          firesSystemMouseHotkey(other, hotkey)) {
        return l10n.sameLabel(action.label);
      }
    }
  }
  // In a browser the app's own do not listen to the mouse.
  if (kind != MouseHotkeyKind.app && !kIsWeb) {
    for (final MapEntry(key: action, value: other) in app.entries) {
      if (other.key != hotkey.key) continue;
      if (kind == MouseHotkeyKind.pushToTalk ||
          firesSystemMouseHotkey(hotkey, other)) {
        return l10n.sameLabel(action.label);
      }
    }
  }
  return null;
}
