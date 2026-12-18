// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/providers/injected_providers.dart';

/// Flat: how the app sits on this computer is not a matter of account.
///
/// The macOS runner reads `rememberWindow` from it too, as
/// `flutter.system_prefs_v1` in the app's defaults (MainFlutterWindow.swift).
const kSystemPrefsKey = 'system_prefs_v1';

@immutable
class SystemPrefs {
  const SystemPrefs({
    this.closeToTray = false,
    this.startMinimized = true,
    this.rememberWindow = true,
    this.reopenChatWindows = false,
    this.language,
  });

  factory SystemPrefs.fromJson(Map<String, Object?> json) => SystemPrefs(
    closeToTray: json['closeToTray'] == true,
    startMinimized: json['startMinimized'] != false,
    rememberWindow: json['rememberWindow'] != false,
    reopenChatWindows: json['reopenChatWindows'] == true,
    language: json['language'] as String?,
  );

  /// What [prefs] holds, for code that runs before there is a
  /// [ProviderContainer] (`main()`, the macOS runner reads the same JSON).
  factory SystemPrefs.read(SharedPreferences prefs) {
    final raw = prefs.getString(kSystemPrefsKey);
    if (raw == null) return const SystemPrefs();
    try {
      return SystemPrefs.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (_) {
      return const SystemPrefs();
    }
  }

  /// Windows: an icon in the notification area, and closing the window
  /// hides it there instead of quitting.
  final bool closeToTray;

  /// Whether the autostart entry starts Hardline minimised. Only written
  /// into that entry, so it has no effect while autostart is off.
  final bool startMinimized;

  /// Whether each window opens again at the size and place it was left at.
  /// See `window_geometry.dart`.
  final bool rememberWindow;

  /// Whether the chats open in windows of their own when Hardline last
  /// closed open in them again (`chat_windows.dart`).
  final bool reopenChatWindows;

  /// The language the app is shown in, as a locale tag (`de`, `pt-BR`), or
  /// null to follow the system.
  final String? language;

  SystemPrefs copyWith({
    bool? closeToTray,
    bool? startMinimized,
    bool? rememberWindow,
    bool? reopenChatWindows,
    String? Function()? language,
  }) => SystemPrefs(
    closeToTray: closeToTray ?? this.closeToTray,
    startMinimized: startMinimized ?? this.startMinimized,
    rememberWindow: rememberWindow ?? this.rememberWindow,
    reopenChatWindows: reopenChatWindows ?? this.reopenChatWindows,
    language: language == null ? this.language : language(),
  );

  Map<String, Object?> toJson() => {
    'closeToTray': closeToTray,
    'startMinimized': startMinimized,
    'rememberWindow': rememberWindow,
    'reopenChatWindows': reopenChatWindows,
    if (language != null) 'language': language,
  };

  @override
  bool operator ==(Object other) =>
      other is SystemPrefs &&
      other.closeToTray == closeToTray &&
      other.startMinimized == startMinimized &&
      other.rememberWindow == rememberWindow &&
      other.reopenChatWindows == reopenChatWindows &&
      other.language == language;

  @override
  int get hashCode => Object.hash(
    closeToTray,
    startMinimized,
    rememberWindow,
    reopenChatWindows,
    language,
  );
}

/// The language picked in Settings › System, or null to follow the system.
///
/// Handed to `MaterialApp.locale`; with null, Flutter matches the system's
/// preferred languages against the ones Hardline ships and falls back to
/// English.
final appLocaleProvider = Provider<Locale?>((ref) {
  final tag = ref.watch(systemPrefsProvider.select((p) => p.language));
  return tag == null ? null : localeFromTag(tag);
});

/// `pt-BR` → `Locale('pt', 'BR')`; `zh-Hans` → a script code.
Locale localeFromTag(String tag) {
  final parts = tag.split(RegExp('[-_]'));
  if (parts.length == 1) return Locale(parts.first);
  final second = parts[1];
  return second.length == 4
      ? Locale.fromSubtags(languageCode: parts.first, scriptCode: second)
      : Locale(parts.first, second);
}

class SystemPrefsController extends Notifier<SystemPrefs> {
  @override
  SystemPrefs build() => SystemPrefs.read(ref.watch(prefsProvider));

  Future<void> update(SystemPrefs Function(SystemPrefs) change) async {
    state = change(state);
    await ref
        .read(prefsProvider)
        .setString(kSystemPrefsKey, jsonEncode(state.toJson()));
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
