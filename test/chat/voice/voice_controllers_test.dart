// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/voice_messages/voice_playback.dart';
import 'package:hardline/features/chat/voice_messages/voice_recording.dart';
import 'package:matrix/matrix.dart';

import '../../support/fake_matrix.dart';
import 'ogg_fixture.dart';
import 'voice_fakes.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('hardline-voice-test');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  group('VoiceRecording', () {
    test('hands back the file, its length from the file, and the waveform, '
        'and leaves nothing on disk', () async {
      final fake = FakeRecorderFactory(
        bytes: oggOpusFixture(granule: 48000 * 2 + 312),
        waveform: const [0, 100, 200],
      );
      final recording = VoiceRecording(
        createRecorder: fake.call,
        directory: () async => temp,
      );
      await recording.start();
      expect(recording.phase, VoiceRecordingPhase.recording);
      expect(fake.last!.started, isTrue);

      final draft = await recording.stop();
      expect(draft, isNotNull);
      expect(draft!.duration, const Duration(seconds: 2));
      expect(draft.waveform, [0, 512, 1024]);
      expect(recording.phase, VoiceRecordingPhase.idle);
      expect(fake.last!.disposed, isTrue);
      expect(temp.listSync(), isEmpty);
      recording.dispose();
    });

    test('drops a recording that is too short to be meant', () async {
      final fake = FakeRecorderFactory(
        bytes: oggOpusFixture(granule: 4800 + 312),
      );
      final recording = VoiceRecording(
        createRecorder: fake.call,
        directory: () async => temp,
      );
      await recording.start();
      expect(await recording.stop(), isNull);
      // A slip of the mouse is no error.
      expect(recording.phase, VoiceRecordingPhase.idle);
      expect(temp.listSync(), isEmpty);
      recording.dispose();
    });

    test('says so when the microphone wrote nothing', () async {
      final fake = FakeRecorderFactory(bytes: null);
      final recording = VoiceRecording(
        createRecorder: fake.call,
        directory: () async => temp,
      );
      await recording.start();
      expect(await recording.stop(), isNull);
      expect(recording.phase, VoiceRecordingPhase.failed);
      expect(recording.error, contains('microphone'));
      recording.dismissError();
      expect(recording.phase, VoiceRecordingPhase.idle);
      recording.dispose();
    });

    test('discarding deletes the file', () async {
      final fake = FakeRecorderFactory(
        bytes: oggOpusFixture(granule: 48000 * 2),
      );
      final recording = VoiceRecording(
        createRecorder: fake.call,
        directory: () async => temp,
      );
      await recording.start();
      await recording.cancel();
      expect(fake.last!.stopped, isTrue);
      expect(recording.phase, VoiceRecordingPhase.idle);
      expect(temp.listSync(), isEmpty);
      recording.dispose();
    });

    test('discarding while it is being finished sends nothing', () async {
      final fake = FakeRecorderFactory(
        bytes: oggOpusFixture(granule: 48000 * 2),
      );
      final recording = VoiceRecording(
        createRecorder: fake.call,
        directory: () async => temp,
      );
      await recording.start();
      final stopping = recording.stop();
      await recording.cancel();
      expect(await stopping, isNull);
      expect(recording.phase, VoiceRecordingPhase.idle);
      expect(temp.listSync(), isEmpty);
      recording.dispose();
    });

    // Closing the composer while the directory is still being made must not
    // leave a recorder running that nothing will ever stop.
    test('disposed while starting opens no microphone', () async {
      final fake = FakeRecorderFactory(
        bytes: oggOpusFixture(granule: 48000 * 2),
      );
      final directory = Completer<Directory>();
      final recording = VoiceRecording(
        createRecorder: fake.call,
        directory: () => directory.future,
      );
      final starting = recording.start();
      recording.dispose();
      directory.complete(temp);
      await starting;

      expect(fake.last, isNull);
      expect(temp.listSync(), isEmpty);
    });
  });

  group('VoicePlayback', () {
    late FakeMatrixClient client;
    late Room room;

    setUp(() {
      client = FakeMatrixClient()..addRoom('!r:x', name: 'Lobby');
      room = client.getRoomById('!r:x')!;
    });

    Event voice(String id) => Event(
      eventId: id,
      senderId: '@lena:x',
      type: EventTypes.Message,
      content: {
        'msgtype': 'm.audio',
        'body': 'Voice message',
        'url': 'mxc://x/$id',
        'info': {'mimetype': 'audio/ogg'},
      },
      originServerTs: DateTime(2026, 12, 13),
      room: room,
    );

    VoicePlayback playback(FakePlayerFactory players) => VoicePlayback(
      createPlayer: players.call,
      download: (event) async => Uint8List.fromList([1, 2, 3]),
      directory: () async => temp,
    );

    test('plays, pauses and resumes one message', () async {
      final players = FakePlayerFactory();
      final controller = playback(players);
      final a = voice(r'$a');

      await controller.toggle(a);
      expect(controller.phaseOf(r'$a'), VoicePlaybackPhase.playing);
      expect(players.last!.playing, isTrue);
      expect(File(players.last!.path).readAsBytesSync(), [1, 2, 3]);

      await controller.toggle(a);
      expect(controller.phaseOf(r'$a'), VoicePlaybackPhase.paused);
      expect(players.last!.playing, isFalse);

      await controller.toggle(a);
      expect(controller.phaseOf(r'$a'), VoicePlaybackPhase.playing);
      expect(players.created, 1);
      controller.dispose();
    });

    test('a second message stops the first and deletes its copy', () async {
      final players = FakePlayerFactory();
      final controller = playback(players);

      await controller.toggle(voice(r'$a'));
      final first = players.last!;
      await controller.toggle(voice(r'$b'));

      expect(first.disposed, isTrue);
      expect(File(first.path).existsSync(), isFalse);
      expect(controller.phaseOf(r'$a'), VoicePlaybackPhase.idle);
      expect(controller.phaseOf(r'$b'), VoicePlaybackPhase.playing);
      controller.dispose();
    });

    test('the end of the message frees the player and the file', () async {
      final players = FakePlayerFactory();
      final controller = playback(players);
      await controller.toggle(voice(r'$a'));
      final player = players.last!;

      player.finish();
      // Going idle waits for the copy to be deleted, which is real file
      // I/O: a fixed number of event-loop turns is not always enough.
      for (var i = 0; i < 100; i++) {
        if (controller.phaseOf(r'$a') == VoicePlaybackPhase.idle) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(controller.phaseOf(r'$a'), VoicePlaybackPhase.idle);
      expect(player.disposed, isTrue);
      expect(File(player.path).existsSync(), isFalse);
      controller.dispose();
    });

    test('the speed carries over to the next message', () async {
      final players = FakePlayerFactory();
      final controller = playback(players);
      await controller.toggle(voice(r'$a'));
      controller.cycleRate();
      expect(controller.rate, 1.5);
      expect(players.last!.rate, 1.5);
      controller.cycleRate();
      controller.cycleRate();
      expect(controller.rate, 1);
      controller.cycleRate();

      await controller.toggle(voice(r'$b'));
      expect(players.last!.rate, 1.5);
      controller.dispose();
    });

    test('a failed download says so', () async {
      final controller = VoicePlayback(
        createPlayer: FakePlayerFactory().call,
        download: (event) async => throw Exception('404'),
        directory: () async => temp,
      );
      await controller.toggle(voice(r'$a'));
      expect(controller.phaseOf(r'$a'), VoicePlaybackPhase.failed);
      expect(controller.errorOf(r'$a'), isNotNull);
      controller.dispose();
    });
  });
}
