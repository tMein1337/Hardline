// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ffi';
import 'dart:io';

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
