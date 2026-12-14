// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ffi';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import '../../core/providers/injected_providers.dart';
import '../../l10n/l10n.dart';

/// What the “Start sharing your screen” hotkey shares.
enum ShareHotkeyTarget {
  focusedWindow,
  focusedScreen,
  ask;

  const ShareHotkeyTarget();

  String get label => switch (this) {
    ShareHotkeyTarget.focusedWindow => l10n.focusedWindow,
    ShareHotkeyTarget.focusedScreen => l10n.focusedScreen,
    ShareHotkeyTarget.ask => l10n.askEachTime,
  };
}

class ShareHotkeyTargetController extends Notifier<ShareHotkeyTarget> {
  static const _key = 'share_hotkey_target_v1';

  @override
  ShareHotkeyTarget build() =>
      ShareHotkeyTarget.values.asNameMap()[ref
          .watch(prefsProvider)
          .getString(_key)] ??
      ShareHotkeyTarget.focusedWindow;

  void set(ShareHotkeyTarget target) {
    state = target;
    ref.read(prefsProvider).setString(_key, target.name);
  }
}

final shareHotkeyTargetProvider =
    NotifierProvider<ShareHotkeyTargetController, ShareHotkeyTarget>(
      ShareHotkeyTargetController.new,
    );

/// Counts requests to open the screen picker from the hotkey; the shell
/// listens and opens it, since only a widget has a context for the dialog.
class SharePickerRequests extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

final sharePickerRequestsProvider = NotifierProvider<SharePickerRequests, int>(
  SharePickerRequests.new,
);

/// The capture source for [target] right now, or null when it cannot be
/// told without asking (then the picker opens instead).
///
/// The focused window is the foreground window: WebRTC names a window source
/// by its handle. A focused screen is only known when there is one screen.
Future<rtc.DesktopCapturerSource?> focusedShareSource(
  ShareHotkeyTarget target,
) async {
  if (target == ShareHotkeyTarget.ask) return null;
  final screens = target == ShareHotkeyTarget.focusedScreen;
  final sources = await rtc.desktopCapturer.getSources(
    types: [screens ? rtc.SourceType.Screen : rtc.SourceType.Window],
  );
  if (screens) return sources.length == 1 ? sources.single : null;
  final window = foregroundWindow();
  if (window == null) return null;
  return sources.where((s) => s.id == '$window').firstOrNull;
}

/// The handle of the window in front, on Windows.
int? foregroundWindow() {
  if (!Platform.isWindows) return null;
  try {
    final user32 = DynamicLibrary.open('user32.dll');
    final get = user32.lookupFunction<IntPtr Function(), int Function()>(
      'GetForegroundWindow',
    );
    final handle = get();
    return handle == 0 ? null : handle;
  } catch (_) {
    return null;
  }
}
