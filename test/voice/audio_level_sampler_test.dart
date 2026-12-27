// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/audio_level_sampler.dart';
import 'package:hardline/features/voice/noise_gate.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
// Not exported, but part of what a track answers with.
// ignore: implementation_imports
import 'package:livekit_client/src/stats/stats.dart';

/// The sampler needs a real `lk.Room` to measure anything, which needs an SFU.
/// What can be tested without one is its lifecycle — and that is where the bug
/// was: `start` did not await `stop`, so `stop`'s tail landed after `start` had
/// finished and wiped the room out from under the timer. Every tick then found
/// no track, and the meter sat on "join a call" for the whole call while
/// nothing in the log said why.
void main() {
  late List<MicLevel> levels;
  late List<Set<String>> audible;
  late AudioLevelSampler sampler;

  setUp(() {
    levels = [];
    audible = [];
    sampler = AudioLevelSampler(
      readGateSettings: () =>
          const GateSettings(enabled: false, thresholdDb: -65, gainDb: 0),
      onMicLevel: levels.add,
      onAudible: audible.add,
    );
  });

  tearDown(() => sampler.dispose());

  test('stopping reports nothing measured and nobody audible', () async {
    await sampler.stop();

    expect(levels, [const MicLevel.none()]);
    expect(audible, [const <String>{}]);
  });

  // `stop` is async and its tail resets the room. If `start` does not wait for
  // it, that reset arrives after the timer is already running.
  test('stopping settles before anything else is asked of it', () async {
    final stopping = sampler.stop();
    expect(levels, isEmpty, reason: 'the tail has not run yet');

    await stopping;
    expect(levels, isNotEmpty);
  });

  test('stopping twice is harmless', () async {
    await sampler.stop();
    await sampler.stop();

    expect(levels.every((level) => level == const MicLevel.none()), isTrue);
  });

  test('disposing is a stop', () async {
    await sampler.dispose();

    expect(levels, isNotEmpty);
    expect(levels.last, const MicLevel.none());
  });

  // Hanging up goes quiet first and stops later, once the state is withdrawn. A
  // reading still under way then must not light a ring again.
  test('a reading that ends after going quiet reports nobody', () async {
    final track = _Track();
    await sampler.start(_Room(track));
    audible.clear();

    // The first reading has nothing to compare with; the second one has.
    await track.asked.moveNext();
    track.answer(energy: 0, duration: 0);
    await track.asked.moveNext();
    audible.clear();
    sampler.quiet();
    track.answer(energy: 1, duration: 1);
    await pumpEventQueue();

    expect(audible, isEmpty);
  });

  test('going quiet while it starts holds', () async {
    final starting = sampler.start(_Room(_Track()));
    sampler.quiet();
    await starting;
    levels.clear();

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(levels, isEmpty);
  });

  test('a reading that ends in the call reports who is heard', () async {
    final track = _Track();
    await sampler.start(_Room(track));

    await track.asked.moveNext();
    track.answer(energy: 0, duration: 0);
    await track.asked.moveNext();
    track.answer(energy: 1, duration: 1);
    await pumpEventQueue();

    expect(audible.last, {'@bob:example.org'});
  });

  for (final (gain, heard) in [
    (0.05, {'@bob:example.org'}),
    (1.0, <String>{}),
    (0.0, <String>{}),
  ]) {
    test('a faint reading played at $gain lights $heard', () async {
      sampler = AudioLevelSampler(
        readGateSettings: () =>
            const GateSettings(enabled: false, thresholdDb: -65, gainDb: 0),
        onMicLevel: levels.add,
        onAudible: audible.add,
        playoutGain: (_, _) => gain,
      );
      final track = _Track();
      await sampler.start(_Room(track));

      await track.asked.moveNext();
      track.answer(energy: 0, duration: 0);
      await track.asked.moveNext();
      // An RMS of 5e-5, under the floor unless the gain made it so.
      track.answer(energy: 2.5e-9, duration: 1);
      await pumpEventQueue();

      expect(audible.last, heard);
    });
  }
}

/// A room with one other person in it, whose audio is [track].
class _Room extends Fake implements lk.Room {
  _Room(this.track);

  final _Track track;

  @override
  lk.LocalParticipant? get localParticipant => null;

  @override
  late final remoteParticipants = UnmodifiableMapView({
    '@bob:example.org': _Participant(track),
  });
}

class _Participant extends Fake implements lk.RemoteParticipant {
  _Participant(this.track);

  final _Track track;

  @override
  String get identity => '@bob:example.org';

  @override
  late final audioTrackPublications = [_Publication(track)];
}

class _Publication extends Fake
    implements lk.RemoteTrackPublication<lk.RemoteAudioTrack> {
  _Publication(this.track);

  @override
  final _Track track;

  @override
  String get sid => 'audio';

  @override
  lk.TrackSource get source => lk.TrackSource.microphone;
}

/// Holds every question for statistics until [answer].
class _Track extends Fake implements lk.RemoteAudioTrack {
  final _questions = StreamController<void>();
  late final asked = StreamIterator(_questions.stream);
  late Completer<AudioReceiverStats?> _pending;

  @override
  Future<AudioReceiverStats?> getReceiverStats() {
    _pending = Completer();
    _questions.add(null);
    return _pending.future;
  }

  void answer({required num energy, required num duration}) =>
      _pending.complete(
        AudioReceiverStats('id', 0)
          ..totalAudioEnergy = energy
          ..totalSamplesDuration = duration,
      );
}
