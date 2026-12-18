// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Copying a secret, such as the recovery key, to the clipboard.
///
/// On Windows an ordinary copy lands in the clipboard history (Win+V) and,
/// with clipboard sync on, in the Microsoft account's cloud clipboard, where
/// it outlives the moment it was needed. Windows honours three extra formats
/// that keep it out of both; password managers set the same ones. On every
/// desktop system the clipboard is cleared again after
/// [kSecretClipboardLifetime] if it still holds the secret.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter/services.dart';
// The Windows clipboard is reached over FFI, which a web build cannot compile.
import 'windows_clipboard.dart'
    if (dart.library.js_interop) 'windows_clipboard_web.dart';

/// How long a copied secret stays on the clipboard.
const kSecretClipboardLifetime = Duration(minutes: 2);

/// Puts [secret] on the clipboard, kept out of history and cloud sync where
/// the system supports that, and takes it off again later.
///
/// Not taken off in a browser: finding out whether the clipboard still holds
/// the secret means reading it, which asks the person for permission out of
/// nowhere (Chrome) or shows a Paste button (Safari), and clearing without
/// looking could wipe whatever they copied since.
Future<void> copySecret(String secret) async {
  if (!(!kIsWeb && Platform.isWindows && setWindowsClipboard(secret))) {
    await Clipboard.setData(ClipboardData(text: secret));
  }
  if (kIsWeb) return;
  Timer(kSecretClipboardLifetime, () async {
    try {
      // A failed read is brief on the desktop (another program has the
      // clipboard open for a moment); what is there is then left alone.
      final current = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (current == secret) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (error) {
      debugPrint('Could not clear the copied secret: $error');
    }
  });
}
