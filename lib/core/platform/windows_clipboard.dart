// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Sets [text] as Unicode text plus the formats that exclude it from
/// clipboard history, cloud clipboard and clipboard monitors. False when the
/// clipboard could not be opened; the caller falls back to a plain copy.
bool setWindowsClipboard(String text) {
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
