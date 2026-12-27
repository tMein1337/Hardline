// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
// winmm and libpulse are reached over FFI, which a web build cannot compile.
import 'call_sound_output.dart'
    if (dart.library.js_interop) 'call_sound_output_web.dart';

/// Which setting switches a [CallSound] on or off.
enum CallSoundKind {
  /// You joining or leaving.
  presence,

  /// Somebody else joining or leaving.
  others,

  /// You muting, deafening or sharing a screen.
  controls,
}

/// The short cues a call plays: people arriving or going, and your own
/// microphone, headphones and screen share switching.
enum CallSound {
  /// You are in the call. A rising pair.
  selfJoin,

  /// You have left the call, or it dropped you. The same pair, falling.
  selfLeave,

  /// Somebody else came into the call you are in. Shorter, higher, quieter.
  otherJoin,

  /// Somebody else left the call you are in.
  otherLeave,

  /// Your microphone went off. A short falling pair.
  mute,

  /// Your microphone came back on. The same pair, rising.
  unmute,

  /// You stopped hearing the call. Lower than the microphone cues, so the
  /// two can be told apart by ear.
  deafen,

  /// You can hear the call again.
  undeafen,

  /// Your screen share went live. A rising three-note figure.
  streamStart,

  /// Your screen share ended. The figure, falling.
  streamStop;

  CallSoundKind get kind => switch (this) {
    selfJoin || selfLeave => CallSoundKind.presence,
    otherJoin || otherLeave => CallSoundKind.others,
    _ => CallSoundKind.controls,
  };
}

/// Sample rate of the synthesised cues. Every output device takes 48 kHz.
const int kCallSoundSampleRate = 48000;

/// One note of a cue: a frequency, when it starts and how long it rings.
typedef _Note = ({double hz, double start, double length});

// C5, G5 for your own cues; E5, B5 for other people's. A fifth apart, so the
// pair reads as one gesture rather than two beeps, and the two sets are far
// enough apart in pitch to tell which one you heard without looking.
const double _c5 = 523.25, _g5 = 783.99, _e5 = 659.25, _b5 = 987.77;

// The microphone between A5 and E5, the headphones a step lower, D5 to G4.
const double _a5 = 880.0, _d5 = 587.33, _g4 = 392.0;

({List<_Note> notes, double volume}) _score(CallSound sound) => switch (sound) {
  CallSound.selfJoin => (
    notes: const [
      (hz: _c5, start: 0.0, length: 0.16),
      (hz: _g5, start: 0.09, length: 0.24),
    ],
    volume: 0.32,
  ),
  CallSound.selfLeave => (
    notes: const [
      (hz: _g5, start: 0.0, length: 0.16),
      (hz: _c5, start: 0.09, length: 0.24),
    ],
    volume: 0.32,
  ),
  CallSound.otherJoin => (
    notes: const [
      (hz: _e5, start: 0.0, length: 0.10),
      (hz: _b5, start: 0.06, length: 0.16),
    ],
    volume: 0.2,
  ),
  CallSound.otherLeave => (
    notes: const [
      (hz: _b5, start: 0.0, length: 0.10),
      (hz: _e5, start: 0.06, length: 0.16),
    ],
    volume: 0.2,
  ),
  CallSound.mute => (
    notes: const [
      (hz: _a5, start: 0.0, length: 0.08),
      (hz: _e5, start: 0.05, length: 0.12),
    ],
    volume: 0.24,
  ),
  CallSound.unmute => (
    notes: const [
      (hz: _e5, start: 0.0, length: 0.08),
      (hz: _a5, start: 0.05, length: 0.12),
    ],
    volume: 0.24,
  ),
  CallSound.deafen => (
    notes: const [
      (hz: _d5, start: 0.0, length: 0.10),
      (hz: _g4, start: 0.07, length: 0.16),
    ],
    volume: 0.26,
  ),
  CallSound.undeafen => (
    notes: const [
      (hz: _g4, start: 0.0, length: 0.10),
      (hz: _d5, start: 0.07, length: 0.16),
    ],
    volume: 0.26,
  ),
  CallSound.streamStart => (
    notes: const [
      (hz: _c5, start: 0.0, length: 0.12),
      (hz: _e5, start: 0.07, length: 0.12),
      (hz: _g5, start: 0.14, length: 0.22),
    ],
    volume: 0.26,
  ),
  CallSound.streamStop => (
    notes: const [
      (hz: _g5, start: 0.0, length: 0.12),
      (hz: _e5, start: 0.07, length: 0.12),
      (hz: _c5, start: 0.14, length: 0.22),
    ],
    volume: 0.26,
  ),
};

/// The cue as signed 16-bit mono PCM at [kCallSoundSampleRate].
///
/// Synthesised rather than shipped as recordings: no asset files whose origin
/// and licence would have to be tracked, and a few kilobytes of code instead.
/// Each note is a sine with a little second harmonic, a 5 ms attack so it does
/// not click, and an exponential decay that ends in silence.
///
/// [volume] scales the cue's own level. The loudest cue is at a third of full
/// scale, so even twice that does not clip.
Int16List callSoundPcm(CallSound sound, {double volume = 1}) {
  final score = _score(sound);
  final end = score.notes.map((n) => n.start + n.length).reduce(math.max);
  final total = (end * kCallSoundSampleRate).ceil();
  final mix = Float64List(total);
  const attack = 0.005;
  for (final note in score.notes) {
    final first = (note.start * kCallSoundSampleRate).round();
    final count = (note.length * kCallSoundSampleRate).round();
    for (var i = 0; i < count && first + i < total; i++) {
      final t = i / kCallSoundSampleRate;
      final rise = t < attack ? t / attack : 1.0;
      // Down to about -50 dB by the end of the note, then a straight fade over
      // the last few milliseconds so the cut is never audible.
      final decay = math.exp(-6 * t / note.length);
      final tail = math.min(1.0, (count - i) / (0.004 * kCallSoundSampleRate));
      final phase = 2 * math.pi * note.hz * t;
      final wave = (math.sin(phase) + 0.25 * math.sin(2 * phase)) / 1.25;
      mix[first + i] += wave * rise * decay * tail;
    }
  }
  final pcm = Int16List(total);
  for (var i = 0; i < total; i++) {
    pcm[i] = (mix[i].clamp(-1.0, 1.0) * score.volume * volume * 32767).round();
  }
  return pcm;
}

/// The cue as a complete RIFF/WAVE file, for players that want a file format.
Uint8List callSoundWav(CallSound sound, {double volume = 1}) {
  final pcm = callSoundPcm(sound, volume: volume);
  final dataBytes = pcm.lengthInBytes;
  final header = ByteData(44)
    ..setUint32(0, 0x52494646) // "RIFF"
    ..setUint32(4, 36 + dataBytes, Endian.little)
    ..setUint32(8, 0x57415645) // "WAVE"
    ..setUint32(12, 0x666d7420) // "fmt "
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little) // PCM
    ..setUint16(22, 1, Endian.little) // mono
    ..setUint32(24, kCallSoundSampleRate, Endian.little)
    ..setUint32(28, kCallSoundSampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461) // "data"
    ..setUint32(40, dataBytes, Endian.little);
  return Uint8List(44 + dataBytes)
    ..setAll(0, header.buffer.asUint8List())
    ..setAll(44, _littleEndian(pcm));
}

Uint8List _littleEndian(Int16List pcm) {
  final out = ByteData(pcm.lengthInBytes);
  for (var i = 0; i < pcm.length; i++) {
    out.setInt16(i * 2, pcm[i], Endian.little);
  }
  return out.buffer.asUint8List();
}

/// Plays [sound] at [volume] on the system's default output, without waiting
/// for it. The volume is the app's, see `VoicePrefsState.appVolume`.
///
/// Never throws: a cue that cannot be played is not worth a failed join or a
/// stuck leave. Each platform uses what it already has, so no audio library
/// is added to the app for a quarter of a second of sound:
///
///  * **Windows:** `PlaySound` from winmm, straight from memory.
///  * **macOS:** `NSSound`, through the `hardline/sound` channel in the runner.
///  * **Linux:** the PulseAudio simple API, which PipeWire also serves, in a
///    short-lived isolate because it blocks until the sound has played.
///  * **Browser:** an `<audio>` element per cue.
///
/// It goes to the default output rather than the device chosen for the call:
/// none of these APIs can pick a device by WebRTC's id, and the default is
/// where every other notification sound of the system goes too.
void playCallSound(CallSound sound, double volume) {
  if (volume <= 0) return;
  if (kIsWeb) {
    playBrowserCallSound(sound, volume);
    return;
  }
  try {
    if (Platform.isWindows) {
      playWindowsCallSound(sound, volume);
    } else if (Platform.isMacOS) {
      _macChannel
          .invokeMethod<void>('play', callSoundWav(sound, volume: volume))
          .catchError((Object error) {
            debugPrint('[voice] call sound failed: $error');
          });
    } else if (Platform.isLinux) {
      final pcm = _littleEndian(callSoundPcm(sound, volume: volume));
      Isolate.run(() => playPulseCallSound(pcm)).catchError((Object error) {
        debugPrint('[voice] call sound failed: $error');
      });
    }
  } catch (error) {
    debugPrint('[voice] call sound failed: $error');
  }
}

const _macChannel = MethodChannel('hardline/sound');
