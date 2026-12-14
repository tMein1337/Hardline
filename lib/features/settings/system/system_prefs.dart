// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';

/// Flat: how the app sits on this computer is not a matter of account.
const _prefsKey = 'system_prefs_v1';

@immutable
class SystemPrefs {
  const SystemPrefs({this.closeToTray = false, this.startMinimized = true});

  factory SystemPrefs.fromJson(Map<String, Object?> json) => SystemPrefs(
    closeToTray: json['closeToTray'] == true,
    startMinimized: json['startMinimized'] != false,
  );

  /// Windows: an icon in the notification area, and closing the window
  /// hides it there instead of quitting.
  final bool closeToTray;

  /// Whether the autostart entry starts Hardline minimised. Only written
  /// into that entry, so it has no effect while autostart is off.
  final bool startMinimized;

  SystemPrefs copyWith({bool? closeToTray, bool? startMinimized}) =>
      SystemPrefs(
        closeToTray: closeToTray ?? this.closeToTray,
        startMinimized: startMinimized ?? this.startMinimized,
      );

  Map<String, Object?> toJson() => {
    'closeToTray': closeToTray,
    'startMinimized': startMinimized,
  };

  @override
  bool operator ==(Object other) =>
      other is SystemPrefs &&
      other.closeToTray == closeToTray &&
      other.startMinimized == startMinimized;

  @override
  int get hashCode => Object.hash(closeToTray, startMinimized);
}

class SystemPrefsController extends Notifier<SystemPrefs> {
  @override
  SystemPrefs build() {
    final raw = ref.watch(prefsProvider).getString(_prefsKey);
    if (raw == null) return const SystemPrefs();
    try {
      return SystemPrefs.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (_) {
      return const SystemPrefs();
    }
  }

  Future<void> update(SystemPrefs Function(SystemPrefs) change) async {
    state = change(state);
    await ref
        .read(prefsProvider)
        .setString(_prefsKey, jsonEncode(state.toJson()));
  }
}

final systemPrefsProvider =
    NotifierProvider<SystemPrefsController, SystemPrefs>(
      SystemPrefsController.new,
    );

/// Only the Windows runner has a tray icon so far.
bool get trayAvailable => !kIsWeb && Platform.isWindows;

const _trayChannel = MethodChannel('hardline/tray');

/// Puts the tray icon up or takes it down as the setting says. Watched by
/// the app's root, so it holds on the sign-in screen too.
final trayEffectsProvider = Provider<void>((ref) {
  if (!trayAvailable) return;
  final on = ref.watch(systemPrefsProvider.select((p) => p.closeToTray));
  _trayChannel.invokeMethod<void>('setEnabled', on).catchError((Object error) {
    debugPrint('[tray] $error');
  });
});
