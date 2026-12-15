// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../attachments/attachment_kind.dart';
import '../attachments/safe_filename.dart';
import '../message_item.dart';
import 'open_copies.dart';

/// What the viewer can page through from [event]: the attachments of the
/// messages its sender sent in a row around it, oldest first. Not the whole
/// room — the arrows stay with what was sent together.
///
/// [items] is the timeline as the message list holds it, newest first.
List<Event> viewerSiblings(List<TimelineItem> items, Event event) {
  final index = items.indexWhere(
    (item) => item is MessageItem && item.event.eventId == event.eventId,
  );
  if (index < 0) return [event];

  bool belongs(TimelineItem item) =>
      item is MessageItem &&
      item.event.senderId == event.senderId &&
      attachmentKindOf(item.event) != null &&
      !item.event.redacted;

  var newest = index;
  while (newest > 0 && belongs(items[newest - 1])) {
    newest--;
  }
  var oldest = index;
  while (oldest < items.length - 1 && belongs(items[oldest + 1])) {
    oldest++;
  }
  return [
    for (var i = oldest; i >= newest; i--) (items[i] as MessageItem).event,
  ];
}

/// Endings that would run something when opened. The viewer offers to save
/// them, never to open them.
const _runnable = {
  'exe', 'com', 'scr', 'bat', 'cmd', 'ps1', 'msi', 'msix', 'appx', 'vbs', //
  'js', 'jse', 'wsf', 'hta', 'lnk', 'jar', 'sh', 'bash', 'zsh', 'fish',
  'command', 'app', 'pkg', 'mpkg', 'dmg', 'appimage', 'run', 'bin', 'out',
  'deb', 'rpm', 'apk', 'reg', 'url', 'desktop', 'py', 'pl', 'rb',
};

String attachmentName(Event event) =>
    event.content.tryGet<String>('filename') ?? event.body;

/// Whether "Open with default app" is offered for [event].
bool canOpenExternally(Event event) {
  final extension = p
      .extension(attachmentName(event))
      .replaceFirst('.', '')
      .toLowerCase();
  return !_runnable.contains(extension);
}

/// Writes the attachment to a file and hands it to the system.
///
/// Into [keepIn] when that is set, like a download that stays. Otherwise a
/// temporary copy, which [copies] deletes again once no program uses it.
Future<void> openExternally(
  Event event, {
  String? keepIn,
  OpenCopies? copies,
}) async {
  if (!canOpenExternally(event)) return;
  final file = await event.downloadAndDecryptAttachment();
  final folder = keepIn != null ? Directory(keepIn) : await openCopiesFolder();
  await folder.create(recursive: true);
  final name = safeFilename(attachmentName(event));
  // A copy from before may still be open somewhere: never write over it.
  final path = await freePath(folder.path, name);
  await File(path).writeAsBytes(file.bytes, flush: true);
  if (keepIn == null) copies?.track(path);
  await launchUrl(Uri.file(path));
}

/// [name] in [folder], or `name (2)`, `name (3)` … if that is taken.
@visibleForTesting
Future<String> freePath(String folder, String name) async {
  final stem = p.basenameWithoutExtension(name);
  final extension = p.extension(name);
  var path = p.join(folder, name);
  for (var n = 2; await File(path).exists(); n++) {
    path = p.join(folder, '$stem ($n)$extension');
  }
  return path;
}
