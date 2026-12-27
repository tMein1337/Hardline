// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/call_sounds.dart';
import 'package:hardline/features/voice/voice_prefs_state.dart';

void main() {
  group('call sounds', () {
    for (final sound in CallSound.values) {
      test('${sound.name} is short, audible and starts and ends silent', () {
        final pcm = callSoundPcm(sound);
        final seconds = pcm.length / kCallSoundSampleRate;
        expect(seconds, inInclusiveRange(0.15, 0.5));

        final peak = pcm.map((s) => s.abs()).reduce((a, b) => a > b ? a : b);
        expect(peak, greaterThan(32767 * 0.1));
        // Headroom: a cue must never be the loudest thing in a call.
        expect(peak, lessThan(32767 * 0.4));

        // No click at either end.
        expect(pcm.first.abs(), lessThan(200));
        expect(pcm.last.abs(), lessThan(200));
      });
    }

    test('other people\'s cues are quieter than your own', () {
      int peak(CallSound s) =>
          callSoundPcm(s).map((v) => v.abs()).reduce((a, b) => a > b ? a : b);
      expect(peak(CallSound.otherJoin), lessThan(peak(CallSound.selfJoin)));
      expect(peak(CallSound.otherLeave), lessThan(peak(CallSound.selfLeave)));
    });

    test('the app volume scales a cue without changing its length', () {
      int peak(double volume) => callSoundPcm(
        CallSound.selfJoin,
        volume: volume,
      ).map((v) => v.abs()).reduce((a, b) => a > b ? a : b);
      expect(peak(0), 0);
      expect(peak(0.5), closeTo(peak(1) / 2, 2));
      expect(peak(kMaxVolume), closeTo(peak(1) * kMaxVolume, 2));
      expect(peak(kMaxVolume), lessThan(32767));
      expect(
        callSoundWav(CallSound.selfJoin, volume: 0.3).length,
        callSoundWav(CallSound.selfJoin).length,
      );
    });

    test('every cue sounds different from every other', () {
      final seen = <String>{};
      for (final sound in CallSound.values) {
        expect(
          seen.add(callSoundPcm(sound).join(',')),
          isTrue,
          reason: '${sound.name} duplicates another cue',
        );
      }
    });

    test('the WAV file has a valid header around the samples', () {
      final wav = callSoundWav(CallSound.selfJoin);
      final pcm = callSoundPcm(CallSound.selfJoin);
      final bytes = ByteData.sublistView(wav);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      expect(bytes.getUint32(4, Endian.little), wav.length - 8);
      expect(bytes.getUint16(22, Endian.little), 1);
      expect(bytes.getUint32(24, Endian.little), kCallSoundSampleRate);
      expect(bytes.getUint16(34, Endian.little), 16);
      expect(bytes.getUint32(40, Endian.little), pcm.length * 2);
      expect(bytes.getInt16(44 + 200, Endian.little), pcm[100]);
    });
  });

  group('sound settings', () {
    test('are on by default, also for settings saved before they existed', () {
      expect(const VoicePrefsState().callSounds, isTrue);
      expect(const VoicePrefsState().participantSounds, isTrue);
      expect(const VoicePrefsState().controlSounds, isTrue);
      final old = VoicePrefsState.fromJson({'version': 2, 'selfMuted': true});
      expect(old.callSounds, isTrue);
      expect(old.participantSounds, isTrue);
      expect(old.controlSounds, isTrue);
    });

    test('survive being switched off', () {
      const state = VoicePrefsState(
        callSounds: false,
        participantSounds: false,
        controlSounds: false,
      );
      expect(VoicePrefsState.fromJson(state.toJson()), state);
    });
  });
}
