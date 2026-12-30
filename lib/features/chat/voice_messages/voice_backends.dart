// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// ogg_opus_player is FFI, which a web build cannot compile.
import 'ogg_backends.dart' if (dart.library.js_interop) 'ogg_backends_web.dart';

/// The native halves of voice messages, behind interfaces so the rest can be
/// tested with fakes.
///
/// Both are `ogg_opus_player`: libopus and libogg for the codec and container
/// on every platform, SDL2 for the audio device on Windows and Linux, and
/// AVFoundation on macOS. It reads and writes Ogg/Opus and nothing else,
/// which is exactly the format of voice messages on Matrix, so nothing is ever
/// converted.

/// Whether this build can record a voice message.
///
/// Not the web build: `ogg_opus_player` is native code, and the browser has
/// no stand-in yet. Where recording is missing the microphone button is left
/// out rather than greyed out.
const bool canRecordVoiceMessages = !kIsWeb;

/// Whether a player is playing, paused or done.
enum VoicePlayerStatus { idle, playing, paused, ended, error }

/// Plays one Ogg/Opus file.
abstract class VoicePlayerBackend {
  ValueListenable<VoicePlayerStatus> get status;

  /// Seconds played.
  double get position;

  void play();
  void pause();

  /// 0.5 to 2.0.
  void setRate(double rate);

  void dispose();
}

/// Records the microphone into one Ogg/Opus file.
abstract class VoiceRecorderBackend {
  void start();

  /// Finishes the file.
  Future<void> stop();

  /// Loudness over the recording, 0..255 per sample. Only after [stop].
  Future<List<int>> waveform();

  void dispose();
}

typedef VoicePlayerFactory = VoicePlayerBackend Function(String path);
typedef VoiceRecorderFactory = VoiceRecorderBackend Function(String path);

final voicePlayerFactoryProvider = Provider<VoicePlayerFactory>(
  (ref) => OggPlayer.new,
);

/// Recording stops on its own after this long.
final voiceMaxLengthProvider = Provider((_) => const Duration(minutes: 15));

final voiceRecorderFactoryProvider = Provider<VoiceRecorderFactory>(
  (ref) => OggRecorder.new,
);
