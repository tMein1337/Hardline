// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Told as a file dialog opens; what it returns is called as that closes.
void Function() Function()? onFileDialog;

/// Runs [open], which shows a file dialog of the system. Every one goes through
/// here: they can all be opened from a chat window, see
/// `shell/window_return.dart`.
Future<T> fileDialog<T>(Future<T> Function() open) async {
  final closed = onFileDialog?.call();
  try {
    return await open();
  } finally {
    closed?.call();
  }
}
