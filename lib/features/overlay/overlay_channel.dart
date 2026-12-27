// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../hotkeys/hotkey.dart';
import 'foreground_linux.dart';

/// One monitor the overlay could be put on.
@immutable
class OverlayMonitor {
  const OverlayMonitor({
    required this.id,
    required this.label,
    required this.primary,
  });

  /// What the runner calls the monitor: the device name on Windows, the
  /// output's name on Linux, the display id on macOS. Empty means "whichever
  /// is primary".
  final String id;
  final String label;
  final bool primary;
}

/// What the runner reports about the application in front.
@immutable
class ForegroundApp {
  const ForegroundApp({required this.executable, required this.title});

  const ForegroundApp.none() : executable = '', title = '';

  /// Lowercased basename, e.g. `javaw.exe`. The key layouts are assigned to.
  final String executable;
  final String title;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ForegroundApp &&
          executable == other.executable &&
          title == other.title;

  @override
  int get hashCode => Object.hash(executable, title);
}

/// Why the runner cannot show the overlay on this desktop at all.
enum OverlayUnavailable {
  /// Wayland, and the compositor has no layer shell — GNOME. A normal window
  /// can neither stay above a game nor cover a monitor there.
  noLayerShell,

  /// X11 without a compositing manager: no window can be see-through.
  noCompositing,
}

/// The app side of the overlay's platform channels.
///
/// Everything here is a no-op where there is no runner half, returning the
/// answer that leaves the caller working rather than throwing; the settings
/// pane says so instead of offering a switch that does nothing — the same
/// shape as the store cipher, which refuses when the SQLite it was built with
/// has no cipher.
class OverlayChannel {
  OverlayChannel() {
    if (!isSupported) return;
    _events.setMethodCallHandler(_onEvent);
    if (Platform.isLinux && isWaylandSession()) {
      final niri = NiriFocusWatcher.fromEnvironment();
      if (niri != null) {
        _niri = niri;
        _niriChanges = niri.changes.listen(_reportForeground);
        unawaited(niri.start());
      }
    }
  }

  static const _control = MethodChannel('hardline/overlay');
  static const _events = MethodChannel('hardline/overlay_events');

  /// The overlay is a topmost, click-through window and a second Flutter
  /// engine. The runner half of it is in `windows/runner/`, `linux/runner/`
  /// and `macos/Runner/`.
  static bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Whether the push-to-talk key is heard while another program is in front.
  ///
  /// Windows only: the runner reads raw input there. macOS would need the
  /// Input Monitoring permission, and Wayland does not show one program
  /// another's keys at all.
  static bool get hasGlobalPushToTalk => !kIsWeb && Platform.isWindows;

  /// Whether the overlay can be kept out of screen captures.
  ///
  /// Windows has a window flag for it, and macOS had one. From macOS 15 on,
  /// ScreenCaptureKit — what screen sharing uses there — ignores it, so the
  /// switch would promise something it cannot keep. Linux has nothing: on X11
  /// every capture sees every window, and on Wayland what a capture contains
  /// is the compositor's decision.
  static bool get canExcludeFromCapture {
    if (kIsWeb) return false;
    if (Platform.isWindows) return true;
    if (!Platform.isMacOS) return false;
    final major = macOSMajorVersion(Platform.operatingSystemVersion);
    return major != null && major < 15;
  }

  /// The major version in `Platform.operatingSystemVersion` on macOS, such as
  /// 14 in "Version 14.6.1 (Build 23G93)".
  @visibleForTesting
  static int? macOSMajorVersion(String version) {
    final match = RegExp(r'Version (\d+)').firstMatch(version);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  /// Whether a chord can be registered for the whole system.
  ///
  /// Not on Wayland, where no program may grab keys from the others. X11,
  /// Windows and macOS all let one program claim a chord.
  static bool get hasGlobalHotkeys =>
      !kIsWeb &&
      (Platform.isWindows ||
          Platform.isMacOS ||
          (Platform.isLinux && !isWaylandSession()));

  NiriFocusWatcher? _niri;
  StreamSubscription<ForegroundApp>? _niriChanges;

  /// The last application reported, so a window change within one application
  /// does not re-push a layout. The Windows runner filters this itself; the
  /// other sources do not.
  String _lastExecutable = '';

  final _foreground = StreamController<ForegroundApp>.broadcast();
  final _hotkeys = StreamController<int>.broadcast();
  final _mouseButtons = StreamController<Hotkey>.broadcast();
  final _pushToTalk = StreamController<bool>.broadcast();
  final _edits = StreamController<String>.broadcast();

  /// Fires when a different *application* comes to the front.
  ///
  /// Already de-duplicated by the runner: alt-tabbing between two windows of
  /// one program is not a layout change, and re-pushing one would restart every
  /// fade on the HUD.
  Stream<ForegroundApp> get foregroundApp => _foreground.stream;

  /// The id of a chord that fired; see [registerHotkey].
  Stream<int> get hotkeys => _hotkeys.stream;

  /// A watched mouse button going down, with the modifiers held at that
  /// moment; see [watchMouseButtons].
  Stream<Hotkey> get mouseButtons => _mouseButtons.stream;

  /// The push-to-talk key going down (true) and up (false); see
  /// [setPushToTalkKey].
  Stream<bool> get pushToTalk => _pushToTalk.stream;

  /// Raw payloads the overlay isolate sent back, for `overlay_wire.dart` to
  /// decode. Kept opaque here so this file knows nothing about the format.
  ///
  /// Named for the first thing that came back over it, a dragged layout. It
  /// also carries the overlay saying it is listening and that it has drawn.
  Stream<String> get edits => _edits.stream;

  Future<void> dispose() async {
    await _niriChanges?.cancel();
    await _niri?.dispose();
    await _foreground.close();
    await _hotkeys.close();
    await _mouseButtons.close();
    await _pushToTalk.close();
    await _edits.close();
  }

  Future<List<OverlayMonitor>> listMonitors() async {
    if (!isSupported) return const [];
    final raw = await _invoke<List<Object?>>('listMonitors');
    if (raw == null) return const [];
    return [
      for (final entry in raw)
        if (entry is Map)
          OverlayMonitor(
            id: entry['id'] is String ? entry['id']! as String : '',
            label: entry['label'] is String ? entry['label']! as String : '',
            primary: entry['primary'] is bool
                ? entry['primary']! as bool
                : false,
          ),
    ];
  }

  /// Brings the overlay up, creating its window and engine on the first call.
  ///
  /// [state] is sent with it rather than pushed afterwards: the engine does not
  /// exist until this call returns, so anything pushed before it would have
  /// been dropped and the HUD would come up blank until somebody spoke.
  ///
  /// [opacity] is what the window is shown *at*, 0..255, applied before it
  /// becomes visible. The controller passes zero and raises it once the
  /// overlay has drawn [state]; see `OverlayDrawn`.
  Future<bool> show({
    required String monitorId,
    required bool clickThrough,
    required bool excludeFromCapture,
    required int opacity,
    required String state,
  }) async {
    if (!isSupported) return false;
    try {
      await _control.invokeMethod<void>('show', {
        'monitor': monitorId,
        'clickThrough': clickThrough,
        'excludeFromCapture': excludeFromCapture,
        'opacity': opacity.clamp(0, 255),
        'state': state,
      });
      return true;
    } on PlatformException catch (error) {
      // The window or its engine would not start. The overlay is then simply
      // unavailable; nothing else in the app depends on it. The message names
      // the step that failed — see `OverlayWindow::Create`.
      debugPrint('[overlay] could not show: ${error.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> hide() => _invoke<void>('hide');

  Future<void> setClickThrough(bool value) =>
      _invoke<void>('setClickThrough', {'value': value});

  /// Which colour the runner turns into a hole.
  ///
  /// Must be sent **before** the HUD paints with it. The two sides agreeing is
  /// what makes the overlay transparent at all; while they disagree nothing is
  /// keyed and the plate sits opaque over the game.
  Future<void> setChromaKey(int argb) =>
      _invoke<void>('setChromaKey', {'value': argb});

  /// How opaque everything the HUD paints is, 0..255.
  ///
  /// The colour-keyed holes stay holes at any value — see `kChromaKey`. This
  /// is the overlay's fade, moved from the widgets to the window because a
  /// layered window has no per-pixel alpha to give them.
  Future<void> setOpacity(int alpha) =>
      _invoke<void>('setOpacity', {'value': alpha.clamp(0, 255)});

  Future<void> setMonitor(String id) => _invoke<void>('setMonitor', {'id': id});

  Future<void> setCaptureExclusion(bool value) =>
      _invoke<void>('setCaptureExclusion', {'value': value});

  Future<void> pushState(String state) =>
      _invoke<void>('pushState', {'state': state});

  /// Binds a global chord, replacing whatever [id] was bound to before.
  ///
  /// Returns false when Windows refused it, which almost always means another
  /// program holds it — that is a fact worth telling the user rather than a
  /// failure to retry.
  Future<bool> registerHotkey(int id, Hotkey hotkey) async {
    if (!isSupported || !hasGlobalHotkeys || !hotkey.isBound) {
      await unregisterHotkey(id);
      return false;
    }
    final ok = await _invoke<bool>('registerHotkey', {
      'id': id,
      'modifiers': hotkey.modifiers,
      'key': hotkey.key,
    });
    return ok ?? false;
  }

  Future<void> unregisterHotkey(int id) =>
      _invoke<void>('unregisterHotkey', {'id': id});

  /// Watches [buttons] system-wide, for the hotkeys bound to one; empty stops.
  ///
  /// [buttons] are the codes in `PushToTalkMouse`. No system registers a mouse
  /// button as a hotkey, so nothing is claimed here: the click still reaches
  /// the program under the pointer. The runner reports only the presses of
  /// these buttons, and nothing about where the pointer is. Goes with
  /// [hasGlobalHotkeys]: Wayland shows one program another's clicks as little
  /// as its keys.
  Future<bool> watchMouseButtons(Set<int> buttons) async {
    if (!hasGlobalHotkeys) return buttons.isEmpty;
    final ok = await _invoke<bool>('watchMouseButtons', {
      'buttons': buttons.toList(),
    });
    return ok ?? false;
  }

  /// Watches [key] system-wide for push to talk; zero stops watching.
  ///
  /// [key] is a Win32 virtual-key code, or one of the three mouse buttons in
  /// `PushToTalkMouse`. **Not a hotkey**: nothing is registered or taken away
  /// from anybody. The runner reads raw input — the key still reaches the
  /// game — and reports only this one key's presses; every other key is
  /// dropped in the runner and never reaches Dart. False when Windows refused
  /// the registration.
  Future<bool> setPushToTalkKey(int key) async {
    if (!hasGlobalPushToTalk) return false;
    final ok = await _invoke<bool>('setPushToTalkKey', {'key': key});
    return ok ?? false;
  }

  /// Asks once, for the case where the overlay is switched on while a game is
  /// already in front and no foreground event is coming.
  Future<ForegroundApp> currentForegroundApp() async {
    final niri = _niri;
    if (niri != null) return niri.current;
    final raw = await _invoke<Map<Object?, Object?>>('foregroundApp');
    return raw == null ? const ForegroundApp.none() : _foregroundOf(raw);
  }

  /// Why the overlay cannot be shown on this desktop, or null when it can.
  ///
  /// Asked of the runner, which is the one that knows whether the compositor
  /// offers what the overlay needs. Null as well where there is no runner to
  /// ask; [show] failing is then the answer.
  Future<OverlayUnavailable?> unavailableReason() async {
    final raw = await _invoke<String>('unavailableReason');
    for (final reason in OverlayUnavailable.values) {
      if (reason.name == raw) return reason;
    }
    return null;
  }

  /// What the runner reports about a window in front.
  ///
  /// Windows names the executable itself. The Linux runner sends the
  /// process id instead, and the name is read here, the same way as for the
  /// windows niri reports — see [executableForPid].
  static ForegroundApp _foregroundOf(Map<Object?, Object?> raw) {
    var executable = raw['executable'] is String
        ? raw['executable']! as String
        : '';
    if (executable.isEmpty && raw['pid'] is int) {
      executable = executableForPid(raw['pid']! as int);
    }
    return ForegroundApp(
      executable: executable,
      title: raw['title'] is String ? raw['title']! as String : '',
    );
  }

  void _reportForeground(ForegroundApp app) {
    if (app.executable.isEmpty || app.executable == _lastExecutable) return;
    _lastExecutable = app.executable;
    if (!_foreground.isClosed) _foreground.add(app);
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    if (!isSupported) return null;
    try {
      return await _control.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      debugPrint('[overlay] $method failed: ${error.message}');
      return null;
    } on MissingPluginException {
      // A build without the runner change, or a widget test. Neither is worth
      // an exception escaping into the call path.
      return null;
    }
  }

  Future<Object?> _onEvent(MethodCall call) async {
    switch (call.method) {
      case 'foregroundApp':
        final args = call.arguments;
        if (args is Map) _reportForeground(_foregroundOf(args));
      case 'hotkey':
        if (call.arguments is int) _hotkeys.add(call.arguments as int);
      case 'mouseButton':
        final args = call.arguments;
        if (args is Map) {
          _mouseButtons.add(Hotkey.fromJson(args.cast<String, Object?>()));
        }
      case 'pushToTalk':
        if (call.arguments is bool) _pushToTalk.add(call.arguments as bool);
      case 'overlayEvent':
        if (call.arguments is String) _edits.add(call.arguments as String);
    }
    return null;
  }
}
