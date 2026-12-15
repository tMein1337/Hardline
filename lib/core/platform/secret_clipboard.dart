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
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

/// How long a copied secret stays on the clipboard.
const kSecretClipboardLifetime = Duration(minutes: 2);

/// Puts [secret] on the clipboard, kept out of history and cloud sync where
/// the system supports that, and takes it off again later.
Future<void> copySecret(String secret) async {
  if (!(Platform.isWindows && _setWindowsClipboard(secret))) {
    await Clipboard.setData(ClipboardData(text: secret));
  }
  Timer(kSecretClipboardLifetime, () async {
    final current = await Clipboard.getData(Clipboard.kTextPlain);
    if (current?.text == secret) {
      await Clipboard.setData(const ClipboardData(text: ''));
    }
  });
}

/// Sets [text] as Unicode text plus the formats that exclude it from
/// clipboard history, cloud clipboard and clipboard monitors. False when the
/// clipboard could not be opened; the caller falls back to a plain copy.
bool _setWindowsClipboard(String text) {
  if (OpenClipboard(NULL) == 0) return false;
  try {
    EmptyClipboard();
    final units = text.codeUnits;
    final memory = GlobalAlloc(GMEM_MOVEABLE, (units.length + 1) * 2);
    if (memory == nullptr) return false;
    final target = GlobalLock(memory).cast<Uint16>();
    for (var i = 0; i < units.length; i++) {
      target[i] = units[i];
    }
    target[units.length] = 0;
    GlobalUnlock(memory);
    if (SetClipboardData(CF_UNICODETEXT, memory.address) == 0) {
      GlobalFree(memory);
      return false;
    }
    // The first counts by being present; the other two carry a DWORD 0. See
    // "Clipboard Formats" in the Windows documentation.
    _setFormat('ExcludeClipboardContentFromMonitorProcessing', 0);
    _setFormat('CanIncludeInClipboardHistory', 0);
    _setFormat('CanUploadToCloudClipboard', 0);
    return true;
  } finally {
    CloseClipboard();
  }
}

void _setFormat(String name, int dword) {
  final namePointer = name.toNativeUtf16();
  try {
    final format = RegisterClipboardFormat(namePointer);
    if (format == 0) return;
    final memory = GlobalAlloc(GMEM_MOVEABLE, 4);
    if (memory == nullptr) return;
    GlobalLock(memory).cast<Uint32>().value = dword;
    GlobalUnlock(memory);
    if (SetClipboardData(format, memory.address) == 0) GlobalFree(memory);
  } finally {
    calloc.free(namePointer);
  }
}
