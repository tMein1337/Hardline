// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// The native halves of `playCallSound`: winmm on Windows, libpulse on Linux.
// Both over FFI, so the web build gets `call_sound_output_web.dart` instead.

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../l10n/l10n.dart';
import 'call_sounds.dart';

// ---------------------------------------------------------------------------
// Windows
// ---------------------------------------------------------------------------

/// Plays [sound] through winmm's `PlaySound`, straight from memory.
/// The web build's player; never reached on the desktop.
void playBrowserCallSound(CallSound sound, double volume) {}

void playWindowsCallSound(CallSound sound, double volume) =>
    _WindowsPlayer.play(sound, volume);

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
  ///
  /// A cue asked for at another volume is written over its old samples: the
  /// length is the same at every volume, so the memory stays valid even while
  /// the cue is still playing from it.
  static final _buffers =
      <CallSound, ({Pointer<Uint8> memory, double volume})>{};

  static void play(CallSound sound, double volume) {
    var buffer = _buffers[sound];
    if (buffer == null || buffer.volume != volume) {
      final wav = callSoundWav(sound, volume: volume);
      final memory = buffer?.memory ?? malloc<Uint8>(wav.length);
      memory.asTypedList(wav.length).setAll(0, wav);
      buffer = _buffers[sound] = (memory: memory, volume: volume);
    }
    // PlaySound plays one sound at a time; a new one stops the last. For two
    // cues in a row (leaving one call to join another) that is the right
    // outcome anyway: the second is the one that matters.
    _playSound(buffer.memory.cast(), 0, _sndMemory | _sndAsync | _sndNoDefault);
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
void playPulseCallSound(Uint8List pcm) {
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
