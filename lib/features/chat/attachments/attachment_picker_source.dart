// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The `file_selector` adapter.
///
/// One of three source files that import an input package; everything else in
/// the feature speaks plain paths and bytes. Swapping `file_selector` for
/// another picker means rewriting this file and nothing else.
library;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import '../../../l10n/l10n.dart';
import 'attachment_staging.dart';

/// Opens the file dialog and returns what was picked, ready for
/// [stageIncoming]: paths on the desktop, the files' bytes in a browser,
/// where a picked file has no path, only a `blob:` address that dart:io
/// cannot open.
Future<IncomingAttachments> pickAttachments({bool media = false}) async {
  final files = media ? await _openMedia() : await openFiles();
  if (!kIsWeb) {
    return (
      paths: [for (final file in files) file.path],
      blobs: const <AttachmentBlob>[],
    );
  }
  final blobs = <AttachmentBlob>[];
  for (final file in files) {
    final bytes = await file.readAsBytes();
    blobs.add((
      bytes: bytes,
      mimeType:
          file.mimeType ??
          lookupMimeType(file.name, headerBytes: bytes) ??
          'application/octet-stream',
      name: file.name,
    ));
  }
  return (paths: const <String>[], blobs: blobs);
}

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
  final file = await openFile(
    acceptedTypeGroups: [
      XTypeGroup(
        label: l10n.images,
        extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp'],
      ),
    ],
  );
  return file?.path;
}

/// Asks where to save a downloaded attachment. Null when the user cancels.
Future<String?> chooseSaveLocation({required String suggestedName}) async {
  final location = await getSaveLocation(
    suggestedName: suggestedName,
    // Windows only appends an extension when a type group declares one, so a
    // file saved as "report" becomes "report.pdf" instead of extensionless.
    // Extensions must be bare here — a leading dot makes IFileSaveDialog
    // produce "report..pdf".
    acceptedTypeGroups: _typeGroupFor(suggestedName),
  );
  return location?.path;
}

List<XTypeGroup> _typeGroupFor(String name) {
  final extension = p.extension(name).replaceFirst('.', '');
  if (extension.isEmpty) return const [];

  return [
    XTypeGroup(label: extension.toUpperCase(), extensions: [extension]),
  ];
}
