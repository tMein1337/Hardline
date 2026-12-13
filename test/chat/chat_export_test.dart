// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/export/chat_export.dart';

void main() {
  final at = DateTime(2026, 12, 13, 14, 3);
  final events = [
    ExportedEvent(
      eventId: r'$1',
      sender: '@ann:example.org',
      senderName: 'Ann',
      time: at,
      type: 'm.room.message',
      body: 'Hello <b>there</b>\nsecond line',
      json: const {'event_id': r'$1'},
    ),
    ExportedEvent(
      eventId: r'$2',
      sender: '@bob:example.org',
      senderName: 'Bob',
      time: at,
      type: 'm.room.member',
      body: 'Bob joined the chat',
      json: const {'event_id': r'$2'},
    ),
  ];

  String write(ExportFormat format) => writeExport(
    format,
    roomName: 'Lobby',
    roomId: '!r:example.org',
    events: events,
    exportedAt: at,
  );

  test('plain text has one line per entry and indents continuations', () {
    final text = write(ExportFormat.text);
    expect(text, contains('[2026-12-13 14:03] Ann: Hello <b>there</b>'));
    expect(text, contains('    second line'));
    expect(text, contains('[2026-12-13 14:03] * Bob joined the chat'));
  });

  test('HTML escapes what people wrote', () {
    final html = write(ExportFormat.html);
    expect(html, contains('Hello &lt;b&gt;there&lt;&#47;b&gt;<br>second'));
    expect(html, isNot(contains('<b>there</b>')));
  });

  test('JSON keeps the events as received', () {
    final json = jsonDecode(write(ExportFormat.json)) as Map<String, Object?>;
    expect(json['room_id'], '!r:example.org');
    expect(json['messages'], [
      {'event_id': r'$1'},
      {'event_id': r'$2'},
    ]);
  });
}
