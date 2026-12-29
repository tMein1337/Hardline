// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/l10n.dart';

/// Win32 virtual-key codes for the three mouse buttons push to talk accepts.
///
/// The left and right buttons are not among them: holding either is how a
/// window is used at all, and every click would open the microphone.
abstract final class PushToTalkMouse {
  static const middle = 0x04; // VK_MBUTTON
  static const back = 0x05; // VK_XBUTTON1
  static const forward = 0x06; // VK_XBUTTON2

  static bool isMouse(int key) =>
      key == middle || key == back || key == forward;
}

/// The release delays the settings offer, in milliseconds.
///
/// A tail after the key comes up, because people let go while the last word is
/// still leaving their mouth. Zero is offered for anybody who would rather
/// hear the cut than the half second after it.
const kPushToTalkReleaseChoicesMs = [0, 100, 200, 400, 800];

/// What a fresh installation waits for after the key comes up.
const kDefaultPushToTalkReleaseMs = 200;

/// The virtual-key code a push-to-talk key is stored as, or null for a key
/// that cannot be one.
///
/// Win32 numbers on every platform, the same as `Hotkey`: Windows is where the
/// key is watched system-wide, and storing the number it reports means there
/// is nothing to translate on the path that runs while somebody holds the key.
/// Elsewhere the in-app source maps Flutter's keys through this same function.
///
/// **Wider than `virtualKeyFor`**, deliberately. A global chord is *taken* from
/// every other program, which is why that one is narrow. Push to talk takes
/// nothing — the key still reaches the game — so a bare letter, Caps Lock or a
/// lone Shift are all fair choices. Left and right modifiers are kept apart:
/// "Left Ctrl to talk, right Ctrl to crouch" is a real binding.
///
/// Escape is missing on purpose: it cancels the capture.
int? pushToTalkKeyFor(LogicalKeyboardKey key) {
  final id = key.keyId;
  // Letters: Flutter reports the lowercase codepoint, Win32 the uppercase.
  if (id >= 0x61 && id <= 0x7A) return id - 0x20;
  if (id >= 0x30 && id <= 0x39) return id;
  return _namedKeys[key];
}

/// The key a mouse button mask stands for, or null when none of the three
/// push to talk accepts is in it.
int? pushToTalkButtonFor(int buttons) {
  if (buttons & kBackMouseButton != 0) return PushToTalkMouse.back;
  if (buttons & kForwardMouseButton != 0) return PushToTalkMouse.forward;
  if (buttons & kMiddleMouseButton != 0) return PushToTalkMouse.middle;
  return null;
}

/// The Flutter button mask for a stored mouse key; zero for a keyboard key.
int _buttonMaskFor(int key) => switch (key) {
  PushToTalkMouse.middle => kMiddleMouseButton,
  PushToTalkMouse.back => kBackMouseButton,
  PushToTalkMouse.forward => kForwardMouseButton,
  _ => 0,
};

/// Whether holding [key] does something to a text field that has the caret:
/// push to talk only watches the key. The modifiers, the locks, the function
/// keys and the mouse do nothing there.
bool pushToTalkTypes(int key) =>
    key != 0 &&
    !PushToTalkMouse.isMouse(key) &&
    !(key >= 0x70 && key <= 0x87) &&
    !(key >= 0xA0 && key <= 0xA5) &&
    !const {0x13, 0x14, 0x91}.contains(key);

/// The key, spelled the way it is printed on the keyboard.
String pushToTalkKeyLabel(int key) {
  if (key == 0) return l10n.notSet;
  if ((key >= 0x41 && key <= 0x5A) || (key >= 0x30 && key <= 0x39)) {
    return String.fromCharCode(key);
  }
  if (key >= 0x70 && key <= 0x87) return 'F${key - 0x6F}';
  if (key >= 0x60 && key <= 0x69) return l10n.pttKeyNumpad('${key - 0x60}');
  return switch (key) {
    PushToTalkMouse.middle => l10n.pttMouseMiddle,
    PushToTalkMouse.back => l10n.pttMouseBack,
    PushToTalkMouse.forward => l10n.pttMouseForward,
    0x20 => l10n.pttKeySpace,
    0x09 => l10n.pttKeyTab,
    0x14 => l10n.pttKeyCapsLock,
    0xA0 => l10n.pttKeyLeft(l10n.shift),
    0xA1 => l10n.pttKeyRight(l10n.shift),
    0xA2 => l10n.pttKeyLeft(l10n.ctrl),
    0xA3 => l10n.pttKeyRight(l10n.ctrl),
    0xA4 => l10n.pttKeyLeft(l10n.alt),
    0xA5 => l10n.pttKeyRight(l10n.alt),
    0x2D => l10n.pttKeyInsert,
    0x2E => l10n.pttKeyDelete,
    0x24 => l10n.pttKeyHome,
    0x23 => l10n.pttKeyEnd,
    0x21 => l10n.pttKeyPageUp,
    0x22 => l10n.pttKeyPageDown,
    0x25 => '←',
    0x26 => '↑',
    0x27 => '→',
    0x28 => '↓',
    0x13 => l10n.pttKeyPause,
    0x91 => l10n.pttKeyScrollLock,
    0x6A => l10n.pttKeyNumpad('*'),
    0x6B => l10n.pttKeyNumpad('+'),
    0x6D => l10n.pttKeyNumpad('-'),
    0x6E => l10n.pttKeyNumpad(','),
    0x6F => l10n.pttKeyNumpad('/'),
    _ => l10n.keyVirtualKey(key),
  };
}

final Map<LogicalKeyboardKey, int> _namedKeys = {
  LogicalKeyboardKey.space: 0x20,
  LogicalKeyboardKey.tab: 0x09,
  LogicalKeyboardKey.capsLock: 0x14,
  LogicalKeyboardKey.shiftLeft: 0xA0,
  LogicalKeyboardKey.shiftRight: 0xA1,
  LogicalKeyboardKey.controlLeft: 0xA2,
  LogicalKeyboardKey.controlRight: 0xA3,
  LogicalKeyboardKey.altLeft: 0xA4,
  LogicalKeyboardKey.altRight: 0xA5,
  LogicalKeyboardKey.insert: 0x2D,
  LogicalKeyboardKey.delete: 0x2E,
  LogicalKeyboardKey.home: 0x24,
  LogicalKeyboardKey.end: 0x23,
  LogicalKeyboardKey.pageUp: 0x21,
  LogicalKeyboardKey.pageDown: 0x22,
  LogicalKeyboardKey.arrowLeft: 0x25,
  LogicalKeyboardKey.arrowUp: 0x26,
  LogicalKeyboardKey.arrowRight: 0x27,
  LogicalKeyboardKey.arrowDown: 0x28,
  LogicalKeyboardKey.pause: 0x13,
  LogicalKeyboardKey.scrollLock: 0x91,
  LogicalKeyboardKey.numpad0: 0x60,
  LogicalKeyboardKey.numpad1: 0x61,
  LogicalKeyboardKey.numpad2: 0x62,
  LogicalKeyboardKey.numpad3: 0x63,
  LogicalKeyboardKey.numpad4: 0x64,
  LogicalKeyboardKey.numpad5: 0x65,
  LogicalKeyboardKey.numpad6: 0x66,
  LogicalKeyboardKey.numpad7: 0x67,
  LogicalKeyboardKey.numpad8: 0x68,
  LogicalKeyboardKey.numpad9: 0x69,
  LogicalKeyboardKey.numpadMultiply: 0x6A,
  LogicalKeyboardKey.numpadAdd: 0x6B,
  LogicalKeyboardKey.numpadSubtract: 0x6D,
  LogicalKeyboardKey.numpadDecimal: 0x6E,
  LogicalKeyboardKey.numpadDivide: 0x6F,
  for (var i = 0; i < 24; i++) _functionKey(i): 0x70 + i,
};

LogicalKeyboardKey _functionKey(int index) => [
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
  LogicalKeyboardKey.f13,
  LogicalKeyboardKey.f14,
  LogicalKeyboardKey.f15,
  LogicalKeyboardKey.f16,
  LogicalKeyboardKey.f17,
  LogicalKeyboardKey.f18,
  LogicalKeyboardKey.f19,
  LogicalKeyboardKey.f20,
  LogicalKeyboardKey.f21,
  LogicalKeyboardKey.f22,
  LogicalKeyboardKey.f23,
  LogicalKeyboardKey.f24,
][index];

/// Whether the microphone may send right now, as far as the key is concerned.
///
/// True from the moment the key goes down until [releaseDelay] after it comes
/// up. Pure Dart and driven by [press] and [release], so the tail — the only
/// part with any timing in it — is testable without a keyboard.
///
/// It says nothing about whether push to talk is switched on. The sampler
/// asks that separately, and only consults this when it is.
class PushToTalkLatch extends ChangeNotifier implements ValueListenable<bool> {
  PushToTalkLatch({required this.releaseDelay});

  /// Read at each release, so a changed setting applies to the next one.
  final Duration Function() releaseDelay;

  bool _value = false;
  Timer? _tail;
  bool _disposed = false;

  @override
  bool get value => _value;

  void press() {
    _tail?.cancel();
    _tail = null;
    _set(true);
  }

  void release() {
    if (!_value || _tail != null) return;
    final delay = releaseDelay();
    if (delay <= Duration.zero) {
      _set(false);
      return;
    }
    _tail = Timer(delay, () {
      _tail = null;
      _set(false);
    });
  }

  /// Shut at once, with no tail. For leaving a call or switching off.
  void reset() {
    _tail?.cancel();
    _tail = null;
    _set(false);
  }

  void _set(bool value) {
    if (_disposed || _value == value) return;
    _value = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _tail?.cancel();
    super.dispose();
  }
}

/// Where presses of the push-to-talk key come from.
abstract class PushToTalkSource {
  /// True when the key goes down, false when it comes up. Repeats of the same
  /// state are allowed and mean nothing.
  Stream<bool> get presses;

  /// Starts watching [key], or stops watching anything when it is zero.
  ///
  /// False when the platform refused, which leaves push to talk unable to
  /// open the microphone — and the settings say so.
  Future<bool> arm(int key);

  Future<void> dispose();
}

/// Push to talk from inside the window: the fallback off Windows.
///
/// macOS will not report keys pressed in another application without the
/// accessibility permission, and Wayland will not report them at all, so this
/// only hears the key while Hardline is in front. Losing focus counts as
/// letting go — a key released in another window is never reported here, and
/// a microphone stuck open is the failure that matters.
class InAppPushToTalkSource implements PushToTalkSource {
  final _presses = StreamController<bool>.broadcast();
  int _key = 0;
  bool _held = false;
  bool _listening = false;
  AppLifecycleListener? _lifecycle;

  @override
  Stream<bool> get presses => _presses.stream;

  @override
  Future<bool> arm(int key) async {
    _key = key;
    _emit(false);
    if (key != 0 && !_listening) {
      _listening = true;
      HardwareKeyboard.instance.addHandler(_onKey);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
      _lifecycle = AppLifecycleListener(onInactive: () => _emit(false));
    } else if (key == 0 && _listening) {
      _stop();
    }
    return true;
  }

  void _stop() {
    _listening = false;
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  bool _onKey(KeyEvent event) {
    if (_key == 0 || pushToTalkKeyFor(event.logicalKey) != _key) return false;
    if (event is KeyDownEvent) _emit(true);
    if (event is KeyUpEvent) _emit(false);
    // Never consumed: the key still does whatever else it does.
    return false;
  }

  void _onPointer(PointerEvent event) {
    final mask = _buttonMaskFor(_key);
    if (mask == 0 || event.kind != PointerDeviceKind.mouse) return;
    _emit(event is! PointerCancelEvent && event.buttons & mask != 0);
  }

  void _emit(bool held) {
    if (held == _held) return;
    _held = held;
    _presses.add(held);
  }

  @override
  Future<void> dispose() async {
    if (_listening) _stop();
    await _presses.close();
  }
}

/// Arms the source while it is wanted and feeds its presses to the latch.
///
/// **Only during a call.** Outside one the key opens nothing, so there is no
/// reason for anything to be watching it — on Windows that watch is
/// system-wide, and the less time it runs the better.
class PushToTalkBinder {
  PushToTalkBinder({required this.source, required this.latch}) {
    _subscription = source.presses.listen(_onPress);
  }

  final PushToTalkSource source;
  final PushToTalkLatch latch;

  StreamSubscription<bool>? _subscription;
  int _wanted = 0;
  bool _disposed = false;
  Future<void> _arming = Future<void>.value();

  /// Whether the platform refused to watch the key it was asked to.
  ValueListenable<bool> get failed => _failed;
  final _failed = ValueNotifier<bool>(false);

  /// Brings the watch in line with the settings and the call.
  void apply({required bool enabled, required int key, required bool inCall}) {
    if (_disposed) return;
    final wanted = enabled && inCall ? key : 0;
    if (wanted == _wanted) return;
    _wanted = wanted;
    // A different key, or none: whatever was held no longer is.
    latch.reset();
    // Queued, so a quick off-and-on cannot reach the platform out of order.
    _arming = _arming.then((_) async {
      if (_disposed) return;
      final ok = await source.arm(wanted);
      if (_disposed) return;
      _failed.value = wanted != 0 && !ok;
    });
  }

  void _onPress(bool down) {
    if (_wanted == 0) return;
    if (down) {
      latch.press();
    } else {
      latch.release();
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _subscription?.cancel();
    _subscription = null;
    latch.reset();
    await _arming;
    if (_wanted != 0) await source.arm(0);
    _failed.dispose();
  }
}
