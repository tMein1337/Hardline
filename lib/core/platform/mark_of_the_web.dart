// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Tells Windows that a file came from the internet.
///
/// Browsers attach a `Zone.Identifier` stream to every download. Windows reads
/// it when the file is opened: SmartScreen checks programs, Office opens
/// documents in Protected View, and installers warn about an unknown
/// publisher. A file Hardline writes itself has no such stream, so without
/// this Windows treats an attachment from a stranger like a file the user made.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';

/// The content of the stream. Zone 3 is "Internet".
@visibleForTesting
const kZoneIdentifier = '[ZoneTransfer]\r\nZoneId=3\r\n';

/// Marks the file at [path] as downloaded from the internet. Does nothing
/// outside Windows, and nothing where the volume cannot hold the stream (FAT,
/// exFAT, some network shares): the file is still there, just unmarked.
Future<void> markFromInternet(String path) async {
  if (kIsWeb || !Platform.isWindows) return;
  await writeZoneIdentifier(path);
}

/// Writes the stream regardless of platform. For tests on NTFS and for
/// [markFromInternet].
@visibleForTesting
Future<void> writeZoneIdentifier(String path) async {
  try {
    await File(
      '$path:Zone.Identifier',
    ).writeAsString(kZoneIdentifier, flush: true);
  } on FileSystemException {
    // No alternate data streams on this volume.
  }
}
