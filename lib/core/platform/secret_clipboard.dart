// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Copying a secret, such as the recovery key, to the clipboard.
///
/// On Windows an ordinary copy lands in the clipboard history (Win+V) and,
/// with clipboard sync on, in the Microsoft account's cloud clipboard, where
/// it outlives the moment it was needed. Windows honours three extra formats
/// that keep it out of both; password managers set the same ones. On every
/// system the clipboard is cleared again after [kSecretClipboardLifetime] if
/// it still holds the secret.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
// The Windows clipboard is reached over FFI, which a web build cannot compile.
import 'windows_clipboard.dart'
    if (dart.library.js_interop) 'windows_clipboard_web.dart';

/// How long a copied secret stays on the clipboard.
const kSecretClipboardLifetime = Duration(minutes: 2);

/// Puts [secret] on the clipboard, kept out of history and cloud sync where
/// the system supports that, and takes it off again later.
Future<void> copySecret(String secret) async {
  if (!(!kIsWeb && Platform.isWindows && setWindowsClipboard(secret))) {
    await Clipboard.setData(ClipboardData(text: secret));
  }
  Timer(kSecretClipboardLifetime, () async {
    try {
      String? current;
      try {
        current = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      } catch (_) {
        // A browser may refuse to read the clipboard (no permission, tab in
        // the background). Then it cannot be told whether the secret is still
        // there, and it is cleared anyway: an emptied clipboard costs less
        // than a recovery key left on it. On the desktop a failed read is
        // brief (another program has the clipboard open for a moment), and
        // what is there is left alone, as before.
        current = kIsWeb ? secret : null;
      }
      if (current == secret) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (error) {
      debugPrint('Could not clear the copied secret: $error');
      // A browser also refuses to write to the clipboard while the tab is in
      // the background. Then it is cleared when the person comes back.
      if (kIsWeb) _clearOnResume(secret);
    }
  });
}

/// The listener waiting to clear a secret once the tab is back in front, if
/// any. One at a time: a newer secret replaces the older one's.
AppLifecycleListener? _pendingClear;

void _clearOnResume(String secret) {
  _pendingClear?.dispose();
  late final AppLifecycleListener listener;
  listener = _pendingClear = AppLifecycleListener(
    onResume: () async {
      listener.dispose();
      if (identical(_pendingClear, listener)) _pendingClear = null;
      try {
        String? current;
        try {
          current = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        } catch (_) {
          current = secret; // As above: unreadable counts as still there.
        }
        if (current == secret) {
          await Clipboard.setData(const ClipboardData(text: ''));
        }
      } catch (error) {
        debugPrint('Could not clear the copied secret: $error');
      }
    },
  );
}
