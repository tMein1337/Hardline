// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/key_backup.dart';
import '../../../core/matrix/plain_sends.dart';
import '../../../core/util/display_name.dart';
import '../message_grouping.dart';
import '../../../l10n/l10n.dart';
import '../../../l10n/matrix_localizations.dart';
import '../attachments/attachment_picker_source.dart' show writeChosenText;

/// What a chat export is written as.
enum ExportFormat {
  html('html'),
  text('txt'),
  json('json');

  const ExportFormat(this.extension);

  String get label => switch (this) {
    ExportFormat.html => 'HTML',
    ExportFormat.text => l10n.plainText,
    ExportFormat.json => 'JSON',
  };

  final String extension;
}

/// How far back an export reaches.
enum ExportRange {
  last100(100),
  last1000(1000),
  everything(null);

  const ExportRange(this.limit);

  String get label => switch (this) {
    ExportRange.last100 => l10n.lastMessages,
    ExportRange.last1000 => l10n.lastMessages2,
    ExportRange.everything => l10n.everythingAccountCanRead,
  };

  /// Null for no limit.
  final int? limit;
}

/// One message as an export writes it: no SDK objects, so the writers can
/// be tested with plain values.
@immutable
class ExportedEvent {
  const ExportedEvent({
    required this.eventId,
    required this.sender,
    required this.senderName,
    required this.time,
    required this.type,
    required this.body,
    this.html,
    this.json = const {},
  });

  final String eventId;
  final String sender;
  final String senderName;
  final DateTime time;
  final String type;

  /// Plain text: the message, or what happened for anything else.
  final String body;

  /// The message's own HTML when it has one (`formatted_body`).
  final String? html;

  /// The whole event as received (decrypted).
  final Map<String, Object?> json;
}

/// The store does not have the newest messages, as after ignoring somebody.
class _HistoryNotThere implements Exception {
  const _HistoryNotThere();

  @override
  String toString() => l10n.syncNotReady;
}

/// Reads the room's history, newest edits applied, oldest first.
///
/// Through a timeline of its own, so the export does not page the one on
/// screen. [onProgress] hears how many events are in hand so far.
Future<List<ExportedEvent>> collectForExport(
  Room room,
  ExportRange range, {
  void Function(int count)? onProgress,
}) async {
  final client = room.client;
  // Another one if the rooms were loaded anew since.
  final current = client.getRoomById(room.id) ?? room;
  void check() {
    final now = client.getRoomById(room.id) ?? current;
    if (!knowsRooms(client) || !identical(now, current)) {
      throw const _HistoryNotThere();
    }
  }

  check();
  final timeline = await current.getTimeline(limit: 100);
  try {
    check();
    final limit = range.limit;
    while (timeline.canRequestHistory &&
        (limit == null || _messages(timeline) < limit)) {
      final before = timeline.events.length;
      await timeline.requestHistory(historyCount: 250);
      check();
      onProgress?.call(timeline.events.length);
      if (timeline.events.length == before) break;
    }
    // The SDK leaves these alone when it reads the store.
    for (final event in timeline.events.where(isUntried).toList()) {
      final readable = await readableEvent(event);
      // Messages may have come meanwhile.
      final index = timeline.events.indexOf(event);
      if (index < 0) continue;
      timeline.events[index] = readable;
      timeline.addAggregatedEvent(readable);
    }
    final out = <ExportedEvent>[];
    for (final event in timeline.events.reversed) {
      final relation = event.relationshipType;
      if (relation == RelationshipTypes.edit ||
          relation == RelationshipTypes.reaction ||
          event.redacted ||
          !isRenderableType(event.type)) {
        continue;
      }
      final shown = event.getDisplayEvent(timeline);
      final html =
          shown.content.tryGet<String>('format') == 'org.matrix.custom.html'
          ? shown.content.tryGet<String>('formatted_body')
          : null;
      out.add(
        ExportedEvent(
          eventId: event.eventId,
          sender: event.senderId,
          senderName: displaySafeName(
            event.senderFromMemoryOrFallback.calcDisplayname(),
          ),
          time: event.originServerTs,
          type: event.type,
          body: shown.calcLocalizedBodyFallback(
            const HardlineMatrixLocalizations(),
            hideReply: true,
            hideEdit: true,
            plaintextBody: true,
          ),
          html: html,
          json: event.toJson(),
        ),
      );
    }
    if (limit != null) {
      final messageAt = [
        for (var i = 0; i < out.length; i++)
          if (isMessageType(out[i].type)) i,
      ];
      if (messageAt.length > limit) {
        out.removeRange(0, messageAt[messageAt.length - limit]);
      }
    }
    return out;
  } finally {
    timeline.cancelSubscriptions();
  }
}

int _messages(Timeline timeline) =>
    timeline.events.where((e) => isMessageType(e.type)).length;

/// `2026-12-13 14:03` in local time.
String _stamp(DateTime time) {
  final t = time.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

/// Writes [events] as [format]. [roomName] heads the file.
String writeExport(
  ExportFormat format, {
  required String roomName,
  required String roomId,
  required List<ExportedEvent> events,
  DateTime? exportedAt,
}) {
  final at = exportedAt ?? DateTime.now();
  switch (format) {
    case ExportFormat.text:
      final buffer = StringBuffer()
        ..writeln(roomName)
        ..writeln('$roomId · exported ${_stamp(at)} from Hardline')
        ..writeln();
      for (final event in events) {
        final lines = event.body.split('\n');
        if (isMessageType(event.type)) {
          buffer.writeln(
            '[${_stamp(event.time)}] ${event.senderName}: ${lines.first}',
          );
        } else {
          buffer.writeln('[${_stamp(event.time)}] * ${lines.first}');
        }
        for (final line in lines.skip(1)) {
          buffer.writeln('    $line');
        }
      }
      return buffer.toString();
    case ExportFormat.json:
      return const JsonEncoder.withIndent('  ').convert({
        'room_name': roomName,
        'room_id': roomId,
        'exported_at': at.toUtc().toIso8601String(),
        'exported_by': 'Hardline',
        'messages': [for (final event in events) event.json],
      });
    case ExportFormat.html:
      const escape = HtmlEscape();
      final buffer = StringBuffer()
        ..writeln('<!DOCTYPE html>')
        ..writeln('<html><head><meta charset="utf-8">')
        ..writeln('<title>${escape.convert(roomName)}</title>')
        ..writeln('<style>$_css</style></head><body>')
        ..writeln('<h1>${escape.convert(roomName)}</h1>')
        ..writeln(
          '<p class="meta">${escape.convert(roomId)} · exported '
          '${_stamp(at)} from Hardline</p>',
        );
      for (final event in events) {
        final time = escape.convert(_stamp(event.time));
        if (!isMessageType(event.type)) {
          buffer.writeln(
            '<div class="event"><span class="time">$time</span> '
            '${escape.convert(event.body)}</div>',
          );
          continue;
        }
        // The message's own HTML is not copied in. It came from somebody
        // else and a saved file opens in a browser: text only.
        final body = escape.convert(event.body).replaceAll('\n', '<br>');
        buffer.writeln(
          '<div class="message"><div class="head">'
          '<span class="name" title="${escape.convert(event.sender)}">'
          '${escape.convert(event.senderName)}</span> '
          '<span class="time">$time</span></div>'
          '<div class="body">$body</div></div>',
        );
      }
      buffer.writeln('</body></html>');
      return buffer.toString();
  }
}

const _css =
    'body{font-family:system-ui,sans-serif;max-width:860px;margin:2em auto;'
    'padding:0 1em;color:#222;background:#fff}'
    '.meta{color:#777}.message{margin:.8em 0}'
    '.name{font-weight:600}.time{color:#888;font-size:.85em}'
    '.body{white-space:normal;margin-top:.15em}'
    '.event{color:#777;font-size:.9em;margin:.4em 0}'
    '@media(prefers-color-scheme:dark){body{background:#1e1f22;color:#ddd}}';

/// Writes [contents] to [path].
///
/// A download of that name in a browser, see [writeChosenText].
Future<void> saveExport(String path, String contents) =>
    writeChosenText(path, contents);
