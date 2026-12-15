// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Which attachments "Open with default app" may hand to the system.
///
/// An allow list, not a block list. Windows alone has dozens of endings that
/// run code when opened (`.cpl`, `.pif`, `.msc`, `.chm`, `.application`,
/// `.settingcontent-ms`, disk images that mount, macro documents, …) and new
/// ones keep appearing. Everything not named here can still be saved and
/// opened from the file manager, where the user sees what it is.
library;

import 'package:path/path.dart' as p;

import 'safe_filename.dart';

/// Endings whose default app shows the file rather than runs it.
///
/// Left out on purpose: `svg` and `html` (they open in a browser, which runs
/// their scripts from a local file), archives (Windows opens them in Explorer,
/// one double-click from whatever is inside), and Office formats that can
/// carry macros (`doc`, `xls`, `ppt`, `docm`, …).
const kOpenableExtensions = {
  // Images
  'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'tif', 'tiff', 'heic', 'heif',
  'avif', 'ico',
  // Documents
  'pdf', 'txt', 'md', 'markdown', 'log', 'csv', 'tsv', 'rtf', 'docx', 'xlsx',
  'pptx', 'odt', 'ods', 'odp', 'epub',
  // Audio
  'mp3', 'ogg', 'oga', 'opus', 'wav', 'flac', 'm4a', 'aac', 'wma',
  // Video
  'mp4', 'm4v', 'webm', 'mkv', 'mov', 'avi', 'wmv',
};

/// The name an attachment called [raw] is written to disk under, and the name
/// to show for it: what the user reads is what they get.
///
/// The sender writes the raw name. Shown as it is, a right-to-left override
/// makes `Foto_` + U+202E + `gnp.lpc` read as `Foto_cpl.png`.
String attachmentFileName(String raw) => safeFilename(raw);

/// Whether a file called [raw] may be opened with its default app.
///
/// Checks the name that is actually written, after [safeFilename] has removed
/// trailing dots, spaces and invisible characters. Checking the raw name let
/// `invoice.exe.` through as "exe." and then wrote `invoice.exe`.
bool isSafeToOpen(String raw) {
  final extension = p
      .extension(attachmentFileName(raw))
      .replaceFirst('.', '')
      .toLowerCase();
  return kOpenableExtensions.contains(extension);
}
