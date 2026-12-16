// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/providers/injected_providers.dart';
import '../../accounts/account_windows.dart';
import 'system_prefs.dart';

/// Opening each window again at the size and place it was left at, as long
/// as Settings › System › "Remember window size and position" is on.
///
/// Every window remembers its own: the main window one, and each window that
/// "Open in new window" opened one per account, so two windows side by side
/// come back side by side.
///
/// **Windows and Linux.** The runner creates the window but shows it only
/// with Flutter's first frame, so [restoreWindowGeometry] runs in `main()`
/// before `runApp` and the window appears where it was, without a jump. The
/// runner reports every move and resize afterwards (`geometryChanged`, already
/// debounced), and [windowGeometryEffectsProvider] stores them here, in the
/// preferences. What is stored is the runner's own description — physical
/// pixels and the normal (not maximised) frame on Windows, GTK's size and,
/// on X11, its position on Linux — and is only ever handed back to it. Each
/// runner checks that the frame still lies on a screen before using it, so a
/// monitor that has since been unplugged does not take the window with it.
/// Wayland does not let an app place its window, so there only the size and
/// whether it was maximised come back.
///
/// **macOS** keeps the frame itself, in the app's defaults, with AppKit's
/// frame autosave, because its window is already on screen before Dart runs.
/// The runner reads the setting from the preferences when it starts, and
/// [windowGeometryEffectsProvider] tells it when the setting changes.
const _channel = MethodChannel('hardline/windows');

/// Where a window's geometry is kept: one key for the main window, one per
/// account for the windows "Open in new window" opened.
@visibleForTesting
String windowGeometryKey(String? windowAccount) => windowAccount == null
    ? 'window_geometry_v1'
    : 'window_geometry_v1.$windowAccount';

/// Whether this platform's runner can put a window back where it was.
bool get windowGeometrySupported => _runnerRestores || _runnerAutosaves;

bool get _runnerRestores => !kIsWeb && (Platform.isWindows || Platform.isLinux);

bool get _runnerAutosaves => !kIsWeb && Platform.isMacOS;

/// Puts this window back where it was. Called in `main()` before `runApp`,
/// while the window is still hidden. Never throws: a window at the default
/// size is the worst that can come of it.
Future<void> restoreWindowGeometry(
  SharedPreferences prefs,
  String? windowAccount,
) async {
  if (!_runnerRestores) return;
  if (!SystemPrefs.read(prefs).rememberWindow) return;
  final geometry = _read(prefs, windowAccount);
  if (geometry == null) return;
  try {
    await _channel.invokeMethod<bool>('restoreGeometry', geometry);
  } catch (error) {
    debugPrint('[window] $error');
  }
}

Map<String, Object?>? _read(SharedPreferences prefs, String? windowAccount) {
  final raw = prefs.getString(windowGeometryKey(windowAccount));
  if (raw == null) return null;
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, Object?> && isValidWindowGeometry(decoded)
        ? decoded
        : null;
  } catch (_) {
    return null;
  }
}

/// Whether [geometry] is something a runner reported: a positive size, and a
/// position either complete or absent (Wayland has none).
@visibleForTesting
bool isValidWindowGeometry(Map<Object?, Object?> geometry) {
  final width = geometry['width'];
  final height = geometry['height'];
  final x = geometry['x'];
  final y = geometry['y'];
  return width is int &&
      height is int &&
      width > 0 &&
      height > 0 &&
      geometry['maximized'] is bool &&
      ((x == null && y == null) || (x is int && y is int));
}

/// Stores what the runner reports while the setting is on, forgets it when
/// the setting is turned off, and on macOS switches the runner's autosave.
/// Watched by the app's root.
final windowGeometryEffectsProvider = Provider<void>((ref) {
  if (!windowGeometrySupported) return;
  final prefs = ref.watch(prefsProvider);
  final windowAccount = ref.watch(windowAccountProvider);
  final remember = ref.watch(
    systemPrefsProvider.select((p) => p.rememberWindow),
  );
  final key = windowGeometryKey(windowAccount);

  if (_runnerAutosaves) {
    _channel.invokeMethod<void>('setRememberGeometry', remember).catchError((
      Object error,
    ) {
      debugPrint('[window] $error');
    });
    return;
  }

  if (!remember) {
    unawaited(prefs.remove(key));
    _channel.setMethodCallHandler(null);
    return;
  }

  Future<void> store(Object? geometry) async {
    if (geometry is! Map || !isValidWindowGeometry(geometry)) return;
    await prefs.setString(key, jsonEncode(geometry.cast<String, Object?>()));
  }

  _channel.setMethodCallHandler((call) async {
    if (call.method == 'geometryChanged') await store(call.arguments);
  });
  ref.onDispose(() => _channel.setMethodCallHandler(null));

  // Turned on just now, or the app just started: what the window is now is
  // what there is to remember until it next moves.
  _channel.invokeMethod<Object?>('getGeometry').then(store).catchError((
    Object error,
  ) {
    debugPrint('[window] $error');
  });
});
