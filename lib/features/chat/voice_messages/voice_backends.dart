// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ogg_opus_player/ogg_opus_player.dart';

/// The native halves of voice messages, behind interfaces so the rest can be
/// tested with fakes.
///
/// Both are `ogg_opus_player`: libopus and libogg for the codec and container
/// on every platform, SDL2 for the audio device on Windows and Linux, and
/// AVFoundation on macOS. It reads and writes Ogg/Opus and nothing else,
/// which is exactly the format of voice messages on Matrix, so nothing is ever
/// converted.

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
  (ref) => _OggPlayer.new,
);

final voiceRecorderFactoryProvider = Provider<VoiceRecorderFactory>(
  (ref) => _OggRecorder.new,
);

class _OggPlayer implements VoicePlayerBackend {
  _OggPlayer(String path) : _player = OggOpusPlayer(path) {
    _player.state.addListener(_sync);
    _sync();
  }

  final OggOpusPlayer _player;
  final _status = ValueNotifier(VoicePlayerStatus.idle);

  void _sync() {
    _status.value = switch (_player.state.value) {
      PlayerState.idle => VoicePlayerStatus.idle,
      PlayerState.playing => VoicePlayerStatus.playing,
      PlayerState.paused => VoicePlayerStatus.paused,
      PlayerState.ended => VoicePlayerStatus.ended,
      PlayerState.error => VoicePlayerStatus.error,
    };
  }

  @override
  ValueListenable<VoicePlayerStatus> get status => _status;

  @override
  double get position => _player.currentPosition;

  @override
  void play() => _player.play();

  @override
  void pause() => _player.pause();

  @override
  void setRate(double rate) => _player.setPlaybackRate(rate.clamp(0.5, 2.0));

  @override
  void dispose() {
    _player.state.removeListener(_sync);
    _player.dispose();
    _status.dispose();
  }
}

class _OggRecorder implements VoiceRecorderBackend {
  _OggRecorder(String path) : _recorder = OggOpusRecorder(path);

  final OggOpusRecorder _recorder;

  @override
  void start() => _recorder.start();

  @override
  Future<void> stop() => _recorder.stop();

  @override
  Future<List<int>> waveform() => _recorder.getWaveformData();

  @override
  void dispose() => _recorder.dispose();
}
