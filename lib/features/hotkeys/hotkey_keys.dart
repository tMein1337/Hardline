// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../voice/push_to_talk.dart';
import 'hotkey.dart';
import '../../l10n/l10n.dart';

/// Translates a key press into the virtual-key code `RegisterHotKey` wants.
///
/// Deliberately narrow: letters, digits and the function keys, and nothing
/// else. A global chord is registered process-wide and taken away from every
/// other program on the machine, so the set it can be built from should be the
/// set people actually expect to bind — not every key Windows has a number for,
/// including the ones a game needs.
///
/// Returns null for anything outside that set, which the capture field shows as
/// "not a key that can be bound" rather than silently accepting and failing at
/// registration time.
int? virtualKeyFor(LogicalKeyboardKey key) {
  final id = key.keyId;

  // Letters. Flutter reports the lowercase codepoint; Win32 virtual-key codes
  // for letters are the uppercase ASCII values.
  const lowerA = 0x61;
  const lowerZ = 0x7A;
  if (id >= lowerA && id <= lowerZ) return id - 0x20;

  // Digits, where the two agree already.
  const zero = 0x30;
  const nine = 0x39;
  if (id >= zero && id <= nine) return id;

  // `LogicalKeyboardKey` overrides `==`, which rules out a const map, and the
  // function keys are not a contiguous range in Flutter's numbering the way
  // they are in Win32's. A dozen comparisons on a key press is nothing.
  final index = _functionKeys.indexOf(key);
  return index < 0 ? null : 0x70 + index;
}

/// [virtualKeyFor], plus the keys that only make sense for a chord Hardline
/// reads itself while it is in front: the arrow keys and the slash.
///
/// Kept apart from [virtualKeyFor] on purpose. These chords are never
/// registered with Windows, so they take nothing from other programs, and an
/// arrow key is exactly what moving through the room list wants.
int? appVirtualKeyFor(LogicalKeyboardKey key) {
  final base = virtualKeyFor(key);
  if (base != null) return base;
  if (key == LogicalKeyboardKey.arrowUp) return kVkUp;
  if (key == LogicalKeyboardKey.arrowDown) return kVkDown;
  if (key == LogicalKeyboardKey.slash) return kVkSlash;
  return null;
}

/// `VK_UP`, `VK_DOWN` and `VK_OEM_2` (the slash on a US keyboard).
const kVkUp = 0x26;
const kVkDown = 0x28;
const kVkSlash = 0xBF;

/// Whether [hotkey] ends in a mouse button rather than a key.
///
/// No system registers a mouse button as a hotkey, so these are watched
/// instead: seen on their way to whatever is in front, and taken from nobody.
bool isMouseHotkey(Hotkey hotkey) => PushToTalkMouse.isMouse(hotkey.key);

/// The chord a press of the mouse [buttons] makes with [modifiers] held, or
/// null for a button that cannot be bound. The left and right ones cannot:
/// see [PushToTalkMouse].
Hotkey? mouseHotkeyFor(int buttons, int modifiers) =>
    switch (pushToTalkButtonFor(buttons)) {
      final int key => Hotkey(modifiers: modifiers, key: key),
      null => null,
    };

/// A chord, spelled the way it would be written down.
String hotkeyLabel(Hotkey hotkey) {
  if (!hotkey.isBound) return l10n.notSet;

  final parts = <String>[
    if (hotkey.modifiers & HotkeyModifier.control != 0) l10n.ctrl,
    if (hotkey.modifiers & HotkeyModifier.alt != 0) l10n.alt,
    if (hotkey.modifiers & HotkeyModifier.shift != 0) l10n.shift,
    _keyName(hotkey.key),
  ];
  return parts.join(' + ');
}

/// The modifier bits currently held down, in Win32 terms.
int modifiersFrom(Set<LogicalKeyboardKey> pressed) {
  var modifiers = 0;
  if (pressed.contains(LogicalKeyboardKey.controlLeft) ||
      pressed.contains(LogicalKeyboardKey.controlRight)) {
    modifiers |= HotkeyModifier.control;
  }
  if (pressed.contains(LogicalKeyboardKey.altLeft) ||
      pressed.contains(LogicalKeyboardKey.altRight)) {
    modifiers |= HotkeyModifier.alt;
  }
  if (pressed.contains(LogicalKeyboardKey.shiftLeft) ||
      pressed.contains(LogicalKeyboardKey.shiftRight)) {
    modifiers |= HotkeyModifier.shift;
  }
  return modifiers;
}

/// [modifiersFrom] for the chords Hardline reads itself. On macOS Command
/// counts as Ctrl there, so Cmd+K does what Ctrl+K does elsewhere.
int appModifiersFrom(Set<LogicalKeyboardKey> pressed) {
  final modifiers = modifiersFrom(pressed);
  final command =
      !kIsWeb &&
      Platform.isMacOS &&
      (pressed.contains(LogicalKeyboardKey.metaLeft) ||
          pressed.contains(LogicalKeyboardKey.metaRight));
  return command ? modifiers | HotkeyModifier.control : modifiers;
}

/// Whether the system-wide [bound] is what the mouse press [pressed] sets
/// off, as long as no other one is bound to exactly [pressed].
///
/// A button bound on its own counts with modifiers held as well: in a game
/// Shift or Ctrl is often held to run or crouch, and muting must not depend on
/// standing still.
bool firesSystemMouseHotkey(Hotkey bound, Hotkey pressed) =>
    isMouseHotkey(bound) &&
    bound.key == pressed.key &&
    (bound.modifiers == 0 || bound.modifiers == pressed.modifiers);

/// Whether a hotkey field is recording, or was a moment ago.
///
/// The press being recorded is seen by the system-wide watch as well, sooner
/// or later than by the field, and must not also run whatever that button
/// does or has just been bound to.
///
/// Per process: another account's window counts as another program here, for
/// this as for every hotkey.
abstract final class HotkeyCapture {
  static const _settle = Duration(milliseconds: 300);
  static Object? _field;
  static DateTime? _ended;

  static void begin(Object field) => _field = field;

  static void end(Object field) {
    if (_field != field) return;
    _field = null;
    _ended = DateTime.now();
  }

  static bool get active {
    if (_field != null) return true;
    final ended = _ended;
    return ended != null && DateTime.now().difference(ended).abs() < _settle;
  }
}

/// Whether a chord is worth offering to Windows.
///
/// A bare letter would be swallowed globally — every time it was typed, in any
/// program — so at least one modifier is required. Function keys are exempt:
/// F13 and up do not appear on most keyboards, but F1 to F12 with no modifier
/// is a binding people genuinely make for a push-to-talk-shaped control, and
/// refusing it would be us deciding for them. Mouse buttons are exempt too:
/// they are only watched, so a bare one costs other programs nothing.
bool isBindable(Hotkey hotkey) {
  if (!hotkey.isBound) return false;
  if (hotkey.modifiers != 0 || isMouseHotkey(hotkey)) return true;
  return hotkey.key >= 0x70 && hotkey.key <= 0x7B;
}

String _keyName(int virtualKey) {
  if (virtualKey >= 0x41 && virtualKey <= 0x5A) {
    return String.fromCharCode(virtualKey);
  }
  if (virtualKey >= 0x30 && virtualKey <= 0x39) {
    return String.fromCharCode(virtualKey);
  }
  if (virtualKey >= 0x70 && virtualKey <= 0x7B) {
    return 'F${virtualKey - 0x6F}';
  }
  if (PushToTalkMouse.isMouse(virtualKey)) {
    return pushToTalkKeyLabel(virtualKey);
  }
  if (virtualKey == kVkUp) return '↑';
  if (virtualKey == kVkDown) return '↓';
  if (virtualKey == kVkSlash) return '/';
  return l10n.keyVirtualKey(virtualKey);
}

/// F1 to F12, in order, so the index is the offset from `VK_F1`.
final _functionKeys = <LogicalKeyboardKey>[
  LogicalKeyboardKey.f1,
  LogicalKeyboardKey.f2,
  LogicalKeyboardKey.f3,
  LogicalKeyboardKey.f4,
  LogicalKeyboardKey.f5,
  LogicalKeyboardKey.f6,
  LogicalKeyboardKey.f7,
  LogicalKeyboardKey.f8,
  LogicalKeyboardKey.f9,
  LogicalKeyboardKey.f10,
  LogicalKeyboardKey.f11,
  LogicalKeyboardKey.f12,
];
