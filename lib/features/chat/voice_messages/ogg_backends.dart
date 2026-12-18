// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:ogg_opus_player/ogg_opus_player.dart';

import 'voice_backends.dart';

class OggPlayer implements VoicePlayerBackend {
  OggPlayer(String path) : _player = OggOpusPlayer(path) {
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

class OggRecorder implements VoiceRecorderBackend {
  OggRecorder(String path) : _recorder = OggOpusRecorder(path);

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
