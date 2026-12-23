// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const _channel = MethodChannel('hardline/exit');

/// Lets the Windows runner ask the app to finish up before its window closes.
///
/// The engine asks (`AppLifecycleListener.onExitRequested`) only when the last
/// window of the process closes, and it counts hidden ones. Once the call
/// overlay had been created, closing the app in a call therefore never hung
/// up. The runner now asks here first (`FlutterWindow::RequestExit`), and the
/// answer comes from the same listeners.
void installWindowsExitHandler() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'requestExit') throw MissingPluginException();
    await WidgetsBinding.instance.handleRequestAppExit();
  });
}
