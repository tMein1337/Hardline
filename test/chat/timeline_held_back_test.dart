// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/voice_messages/voice_recording.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

void main() {
  const roomId = '!room:example.org';

  test('sends no reaction while the room is held back', () async {
    final client = FakeMatrixClient()..addRoom(roomId);
    var heldBack = true;
    final controller = TimelineController(
      client: client,
      roomId: roomId,
      isHeldBack: () => heldBack,
    );
    addTearDown(controller.dispose);
    final message = Event(
      type: EventTypes.Message,
      content: {'msgtype': 'm.text', 'body': 'Hey'},
      eventId: r'$1',
      senderId: '@sofia:example.org',
      originServerTs: DateTime(2026),
      room: client.getRoomById(roomId)!,
    );
    bool sent() =>
        client.calls.any((call) => call.startsWith('send $roomId m.reaction'));

    await controller.react(message, 'x');
    expect(sent(), isFalse);
    heldBack = false;
    await controller.react(message, 'x');
    expect(sent(), isTrue);
  });

  test('sends the rest of the files once the room is not held back', () async {
    final client = FakeMatrixClient();
    var heldBack = false;
    // After the first one.
    final room = _Room(
      id: roomId,
      client: client,
      onSend: () => heldBack = true,
    );
    client.rooms.add(room);
    final controller = TimelineController(
      client: client,
      roomId: roomId,
      isHeldBack: () => heldBack,
    );
    addTearDown(controller.dispose);
    final done = controller.sendFiles([
      MatrixFile(bytes: Uint8List(1), name: 'a.txt'),
      MatrixFile(bytes: Uint8List(1), name: 'b.txt'),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(room.sent, ['a.txt']);
    heldBack = false;
    await done;
    expect(room.sent, ['a.txt', 'b.txt']);

    // Nor the text that goes with them.
    heldBack = true;
    var over = false;
    final other = TimelineController(
      client: client,
      roomId: roomId,
      isHeldBack: () => heldBack && !over,
      isOver: () => over,
    );
    addTearDown(other.dispose);
    final left = other.sendFiles([
      MatrixFile(bytes: Uint8List(1), name: 'c.txt'),
      MatrixFile(bytes: Uint8List(1), name: 'd.txt'),
    ], caption: 'Hey');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // Another account was switched to, which knows nothing of the room.
    over = true;
    await left;
    expect(room.sent, ['a.txt', 'b.txt']);
    expect(client.sentMessages, isEmpty);

    // Nor does it wait for a room that was left.
    over = false;
    heldBack = false;
    // Somebody was ignored: the next sync brings the room anew.
    heldBack = true;
    final last = other.sendFiles([
      MatrixFile(bytes: Uint8List(1), name: 'e.txt'),
    ]);
    await pumpEventQueue();
    // Which one tells of before.
    client.synced();
    await pumpEventQueue();
    client.rooms.clear();
    heldBack = false;
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(room.sent, ['a.txt', 'b.txt']);
    final anew = _Room(id: roomId, client: client, onSend: () {});
    // Brought back by a message on its way, with nothing known of it.
    client.prevBatch = null;
    client.rooms.add(anew);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(anew.sent, isEmpty);
    client.prevBatch = 's9';
    await last;
    expect(anew.sent, ['e.txt']);
    // Still missing after that, it was left.
    client.rooms.clear();
    final gone = other.untilWritable();
    client.synced();
    expect(await gone, isFalse);
    client.rooms
      ..clear()
      ..add(room);
    heldBack = true;
    room.membership = Membership.leave;
    await other.sendFiles([MatrixFile(bytes: Uint8List(1), name: 'f.txt')]);
    expect(room.sent, ['a.txt', 'b.txt']);
  });

  test('sends no voice message to a room not known yet', () async {
    // As right after ignoring somebody.
    final client = FakeMatrixClient()..prevBatch = null;
    final bare = _Room(id: roomId, client: client, onSend: () {});
    client.rooms.add(bare);
    final controller = TimelineController(client: client, roomId: roomId);
    addTearDown(controller.dispose);
    final done = controller.sendVoiceMessage(
      VoiceDraft(
        bytes: Uint8List(1),
        duration: const Duration(seconds: 1),
        waveform: const [],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(bare.sent, isEmpty);
    client.prevBatch = 's9';
    await done;
    expect(bare.sent, ['Voice message.ogg']);
  });

  test('sends a text although the room is missing for now', () async {
    final client = FakeMatrixClient()..prevBatch = null;
    final controller = TimelineController(client: client, roomId: roomId);
    addTearDown(controller.dispose);
    await controller.send('Hey');
    expect(client.sentMessages, hasLength(1));
    // Not into one that was left.
    client.prevBatch = 's9';
    client.rooms.clear();
    await controller.send('Hey');
    expect(client.sentMessages, hasLength(1));
  });
}

/// A room that notes the files sent to it.
class _Room extends Room {
  _Room({required super.id, required super.client, required this.onSend});

  final void Function() onSend;
  final sent = <String>[];

  @override
  Future<String?> sendFileEvent(
    MatrixFile file, {
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    int? shrinkImageMaxDimension,
    MatrixImageFile? thumbnail,
    Map<String, dynamic>? extraContent,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    sent.add(file.name);
    onSend();
    return null;
  }
}
