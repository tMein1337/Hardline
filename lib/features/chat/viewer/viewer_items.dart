// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/platform/mark_of_the_web.dart';
import '../attachments/attachment_kind.dart';
import '../attachments/open_policy.dart';
import '../attachments/safe_filename.dart';
import '../message_item.dart';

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

String attachmentName(Event event) =>
    event.content.tryGet<String>('filename') ?? event.body;

/// Whether "Open with default app" is offered for [event].
bool canOpenExternally(Event event) => isSafeToOpen(attachmentName(event));

/// Writes the attachment to a temporary folder and hands it to the system.
Future<void> openExternally(Event event) async {
  if (!canOpenExternally(event)) return;
  final file = await event.downloadAndDecryptAttachment();
  final temp = await getTemporaryDirectory();
  final folder = Directory(p.join(temp.path, 'hardline-open'));
  await folder.create(recursive: true);
  final path = p.join(folder.path, safeFilename(attachmentName(event)));
  await File(path).writeAsBytes(file.bytes, flush: true);
  await markFromInternet(path);
  await launchUrl(Uri.file(path));
}
