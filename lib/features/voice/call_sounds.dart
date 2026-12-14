// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import '../../l10n/l10n.dart';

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
Int16List callSoundPcm(CallSound sound) {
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
    pcm[i] = (mix[i].clamp(-1.0, 1.0) * score.volume * 32767).round();
  }
  return pcm;
}

/// The cue as a complete RIFF/WAVE file, for players that want a file format.
Uint8List callSoundWav(CallSound sound) {
  final pcm = callSoundPcm(sound);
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

/// Plays [sound] on the system's default output, without waiting for it.
///
/// Never throws: a cue that cannot be played is not worth a failed join or a
/// stuck leave. Each platform uses what it already has, so no audio library
/// is added to the app for a quarter of a second of sound:
///
///  * **Windows:** `PlaySound` from winmm, straight from memory.
///  * **macOS:** `NSSound`, through the `hardline/sound` channel in the runner.
///  * **Linux:** the PulseAudio simple API, which PipeWire also serves, in a
///    short-lived isolate because it blocks until the sound has played.
///
/// It goes to the default output rather than the device chosen for the call:
/// none of these APIs can pick a device by WebRTC's id, and the default is
/// where every other notification sound of the system goes too.
void playCallSound(CallSound sound) {
  try {
    if (Platform.isWindows) {
      _WindowsPlayer.play(sound);
    } else if (Platform.isMacOS) {
      _macChannel.invokeMethod<void>('play', callSoundWav(sound)).catchError((
        Object error,
      ) {
        debugPrint('[voice] call sound failed: $error');
      });
    } else if (Platform.isLinux) {
      final pcm = _littleEndian(callSoundPcm(sound));
      Isolate.run(() => _playPulse(pcm)).catchError((Object error) {
        debugPrint('[voice] call sound failed: $error');
      });
    }
  } catch (error) {
    debugPrint('[voice] call sound failed: $error');
  }
}

const _macChannel = MethodChannel('hardline/sound');

// ---------------------------------------------------------------------------
// Windows
// ---------------------------------------------------------------------------

typedef _PlaySoundNative = Int32 Function(Pointer<Void>, IntPtr, Uint32);
typedef _PlaySoundDart = int Function(Pointer<Void>, int, int);

abstract final class _WindowsPlayer {
  static const _sndAsync = 0x0001;
  static const _sndNoDefault = 0x0002;
  static const _sndMemory = 0x0004;

  static final _playSound = DynamicLibrary.open(
    'winmm.dll',
  ).lookupFunction<_PlaySoundNative, _PlaySoundDart>('PlaySoundW');

  /// One buffer per cue, allocated on first use and never freed.
  ///
  /// `SND_ASYNC` returns before the sound has played, and the memory has to
  /// stay valid until it has — PlaySound reads from it as it goes. Ten cues of
  /// a few kilobytes each, so keeping them for the life of the process is far
  /// simpler than finding out when it is safe to let go.
  static final _buffers = <CallSound, Pointer<Uint8>>{};

  static void play(CallSound sound) {
    final buffer = _buffers.putIfAbsent(sound, () {
      final wav = callSoundWav(sound);
      final memory = malloc<Uint8>(wav.length);
      memory.asTypedList(wav.length).setAll(0, wav);
      return memory;
    });
    // PlaySound plays one sound at a time; a new one stops the last. For two
    // cues in a row (leaving one call to join another) that is the right
    // outcome anyway: the second is the one that matters.
    _playSound(buffer.cast(), 0, _sndMemory | _sndAsync | _sndNoDefault);
  }
}

// ---------------------------------------------------------------------------
// Linux
// ---------------------------------------------------------------------------

final class _PaSampleSpec extends Struct {
  @Int32()
  external int format;
  @Uint32()
  external int rate;
  @Uint8()
  external int channels;
}

typedef _PaNewNative =
    Pointer<Void> Function(
      Pointer<Utf8>,
      Pointer<Utf8>,
      Int32,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<_PaSampleSpec>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Int32>,
    );
typedef _PaNewDart =
    Pointer<Void> Function(
      Pointer<Utf8>,
      Pointer<Utf8>,
      int,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<_PaSampleSpec>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Int32>,
    );
typedef _PaWriteNative =
    Int32 Function(Pointer<Void>, Pointer<Void>, Size, Pointer<Int32>);
typedef _PaWriteDart =
    int Function(Pointer<Void>, Pointer<Void>, int, Pointer<Int32>);
typedef _PaDrainNative = Int32 Function(Pointer<Void>, Pointer<Int32>);
typedef _PaDrainDart = int Function(Pointer<Void>, Pointer<Int32>);
typedef _PaFreeNative = Void Function(Pointer<Void>);
typedef _PaFreeDart = void Function(Pointer<Void>);

/// Plays little-endian 16-bit mono [pcm] and returns once it has been heard.
///
/// Runs in its own isolate: `pa_simple_drain` blocks for the length of the
/// sound. libpulse-simple is on every desktop that has PulseAudio or PipeWire's
/// Pulse server, and the Nix package puts pulseaudio's libraries on the
/// library path already (`nix/runtime-libs.nix`).
void _playPulse(Uint8List pcm) {
  const playback = 1; // PA_STREAM_PLAYBACK
  const s16le = 3; // PA_SAMPLE_S16LE
  final lib = DynamicLibrary.open('libpulse-simple.so.0');
  final paNew = lib.lookupFunction<_PaNewNative, _PaNewDart>('pa_simple_new');
  final paWrite = lib.lookupFunction<_PaWriteNative, _PaWriteDart>(
    'pa_simple_write',
  );
  final paDrain = lib.lookupFunction<_PaDrainNative, _PaDrainDart>(
    'pa_simple_drain',
  );
  final paFree = lib.lookupFunction<_PaFreeNative, _PaFreeDart>(
    'pa_simple_free',
  );

  using((arena) {
    final spec = arena<_PaSampleSpec>()
      ..ref.format = s16le
      ..ref.rate = kCallSoundSampleRate
      ..ref.channels = 1;
    final error = arena<Int32>();
    final data = arena<Uint8>(pcm.length);
    data.asTypedList(pcm.length).setAll(0, pcm);
    final stream = paNew(
      nullptr,
      'Hardline'.toNativeUtf8(allocator: arena),
      playback,
      nullptr,
      l10n.callSound.toNativeUtf8(allocator: arena),
      spec,
      nullptr,
      nullptr,
      error,
    );
    if (stream == nullptr) {
      throw StateError('pa_simple_new failed (${error.value})');
    }
    try {
      if (paWrite(stream, data.cast(), pcm.length, error) < 0) {
        throw StateError('pa_simple_write failed (${error.value})');
      }
      paDrain(stream, error);
    } finally {
      paFree(stream);
    }
  });
}
