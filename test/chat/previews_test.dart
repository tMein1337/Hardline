// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/attachments/file_types.dart';
import 'package:hardline/features/chat/attachments/text_files.dart';
import 'package:hardline/features/chat/message_item.dart';
import 'package:hardline/features/chat/viewer/viewer_items.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

void main() {
  group('file types', () {
    test('come from the ending, then the MIME type', () {
      expect(fileTypeOf('flake.nix')!.label, 'Nix');
      expect(fileTypeOf('Report.PDF')!.label, 'PDF');
      expect(fileTypeOf('.gitignore')!.label, 'Git');
      expect(fileTypeOf('noext', mimeType: 'image/png')!.label, 'Image');
      expect(fileTypeOf('mystery.qqq'), isNull);
    });

    test('every ending belongs to one type', () {
      final seen = <String>{};
      for (final type in allFileTypes) {
        for (final extension in type.extensions) {
          expect(seen.add(extension), isTrue, reason: extension);
        }
      }
      expect(allFileTypes.length, greaterThanOrEqualTo(39));
    });
  });

  group('text files', () {
    test('are told by ending or MIME type', () {
      expect(isTextFile('build.sh'), isTrue);
      expect(isTextFile('notes', mimeType: 'text/plain'), isTrue);
      expect(isTextFile('photo.png', mimeType: 'image/png'), isFalse);
    });

    test('decode with a marker when cut', () {
      final small = TextFileLines.decode(
        Uint8List.fromList(utf8.encode('a\nb\r\nc')),
      );
      expect(small.lines, ['a', 'b', 'c']);
      expect(small.cut, isFalse);

      final big = TextFileLines.decode(
        Uint8List(kMaxTextBytes + 10)..fillRange(0, kMaxTextBytes + 10, 0x61),
      );
      expect(big.cut, isTrue);
      expect(big.lines.single.length, kMaxTextBytes);
    });
  });

  group('the viewer', () {
    late Room room;

    setUp(() {
      final client = FakeMatrixClient();
      client.addRoom('!r:x', name: 'Lobby');
      room = client.getRoomById('!r:x')!;
    });

    Event file(String id, String sender, {String msgtype = 'm.file'}) => Event(
      eventId: id,
      senderId: sender,
      type: EventTypes.Message,
      content: {'msgtype': msgtype, 'body': '$id.txt', 'url': 'mxc://x/$id'},
      originServerTs: DateTime(2026),
      room: room,
    );

    test('pages through what one person sent in a row', () {
      // Newest first, as the message list holds them.
      final items = <TimelineItem>[
        MessageItem(event: file('e5', '@b:x'), showHeader: true),
        MessageItem(event: file('e4', '@a:x'), showHeader: true),
        MessageItem(
          event: file('e3', '@a:x', msgtype: 'm.image'),
          showHeader: false,
        ),
        MessageItem(
          event: file('e2', '@a:x', msgtype: 'm.text'),
          showHeader: false,
        ),
        MessageItem(event: file('e1', '@a:x'), showHeader: true),
      ];
      final siblings = viewerSiblings(items, (items[2] as MessageItem).event);
      expect(siblings.map((e) => e.eventId), ['e3', 'e4']);
    });

    test('takes an edited one as it was first sent', () {
      final edit = file('edit', '@a:x')..content['url'] = 'mxc://x/e2';
      final items = <TimelineItem>[
        MessageItem(
          event: edit,
          original: file('e2', '@a:x'),
          showHeader: false,
        ),
        MessageItem(event: file('e1', '@a:x'), showHeader: true),
      ];
      final siblings = viewerSiblings(items, file('e2', '@a:x'));
      expect(siblings.map((e) => e.eventId), ['e1', 'e2']);
    });

    test('never offers to open something that would run', () {
      expect(canOpenExternally(file('setup.exe', '@a:x')), isTrue);
      final exe = Event(
        eventId: 'x',
        senderId: '@a:x',
        type: EventTypes.Message,
        content: {'msgtype': 'm.file', 'body': 'setup.exe'},
        originServerTs: DateTime(2026),
        room: room,
      );
      expect(canOpenExternally(exe), isFalse);
    });
  });
}
