// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The `file_selector` adapter.
///
/// One of three source files that import an input package; everything else in
/// the feature speaks plain paths and bytes. Swapping `file_selector` for
/// another picker means rewriting this file and nothing else.
library;

import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../../l10n/l10n.dart';
import '../../../core/platform/file_dialog.dart';
import '../../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../../core/platform/browser_web.dart'
    show downloadBytes;
import 'attachment_staging.dart' show stagePicked;

/// Opens the file dialog and returns the picked files, for [stagePicked].
///
/// Files rather than paths: in a browser a picked file has no path, only a
/// `blob:` address that dart:io cannot open.
Future<List<XFile>> pickAttachments({bool media = false}) =>
    fileDialog(media ? _openMedia : openFiles);

/// The file dialog for photos and videos, with "All files" still on offer
/// in the type list.
Future<List<XFile>> _openMedia() => openFiles(
  acceptedTypeGroups: [
    XTypeGroup(
      label: l10n.photosVideos,
      extensions: [
        'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'bmp', //
        'mp4', 'mov', 'webm', 'mkv', 'avi', 'm4v',
      ],
    ),
    XTypeGroup(label: l10n.allFiles),
  ],
);

/// Opens the system file dialog filtered to images. Null when the user cancels.
///
/// Used by the avatar picker rather than [pickAttachments] because a
/// homeserver rejects a non-image avatar after the upload has already happened —
/// filtering here turns that into a dialog that simply does not offer the file.
Future<String?> pickImagePath() async {
  final file = await fileDialog(
    () => openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: l10n.images,
          extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp'],
        ),
      ],
    ),
  );
  return file?.path;
}

/// Asks where to save a file. Null when the user cancels.
///
/// A browser has no save dialog: there the answer is [suggestedName], which
/// [writeChosenFile] and [writeChosenText] turn into a download of that name.
Future<String?> chooseSaveLocation({required String suggestedName}) async {
  if (kIsWeb) return suggestedName;
  final location = await fileDialog(
    () => getSaveLocation(
      suggestedName: suggestedName,
      // Windows only appends an extension when a type group declares one, so a
      // file saved as "report" becomes "report.pdf" instead of extensionless.
      // Extensions must be bare here — a leading dot makes IFileSaveDialog
      // produce "report..pdf".
      acceptedTypeGroups: _typeGroupFor(suggestedName),
    ),
  );
  return location?.path;
}

/// Writes [bytes] to [path], a place [chooseSaveLocation] returned: the file
/// on the desktop, a download named [path] in a browser.
Future<void> writeChosenFile(String path, Uint8List bytes) async {
  if (kIsWeb) {
    downloadBytes(bytes, path);
    return;
  }
  await File(path).writeAsBytes(bytes, flush: true);
}

/// [writeChosenFile] for text, as UTF-8.
Future<void> writeChosenText(String path, String text) =>
    writeChosenFile(path, Uint8List.fromList(utf8.encode(text)));

List<XTypeGroup> _typeGroupFor(String name) {
  final extension = p.extension(name).replaceFirst('.', '');
  if (extension.isEmpty) return const [];

  return [
    XTypeGroup(label: extension.toUpperCase(), extensions: [extension]),
  ];
}
