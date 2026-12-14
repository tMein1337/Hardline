// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hardline/features/chat/voice_messages/voice_backends.dart';

/// Writes [bytes] to the recording's path when stopped; null writes nothing,
/// like a microphone that could not be opened.
class FakeRecorderFactory {
  FakeRecorderFactory({required this.bytes, this.waveform = const [10, 20]});

  final Uint8List? bytes;
  final List<int> waveform;
  FakeRecorder? last;

  VoiceRecorderBackend call(String path) =>
      last = FakeRecorder(path, bytes, waveform);
}

class FakeRecorder implements VoiceRecorderBackend {
  FakeRecorder(this.path, this._bytes, this._waveform);

  final String path;
  final Uint8List? _bytes;
  final List<int> _waveform;
  bool started = false;
  bool stopped = false;
  bool disposed = false;

  @override
  void start() {
    started = true;
    // The native recorder creates its file as soon as it opens.
    if (_bytes != null) File(path).writeAsBytesSync(const []);
  }

  @override
  Future<void> stop() async {
    stopped = true;
    final bytes = _bytes;
    if (bytes != null) await File(path).writeAsBytes(bytes);
  }

  @override
  Future<List<int>> waveform() async => _waveform;

  @override
  void dispose() => disposed = true;
}

class FakePlayerFactory {
  FakePlayer? last;
  int created = 0;

  VoicePlayerBackend call(String path) {
    created++;
    return last = FakePlayer(path);
  }
}

class FakePlayer implements VoicePlayerBackend {
  FakePlayer(this.path);

  final String path;
  final _status = ValueNotifier(VoicePlayerStatus.idle);
  bool disposed = false;
  double rate = 1;

  bool get playing => _status.value == VoicePlayerStatus.playing;

  /// Plays to the end, as the native player reports it.
  void finish() => _status.value = VoicePlayerStatus.ended;

  @override
  ValueListenable<VoicePlayerStatus> get status => _status;

  @override
  double position = 0;

  @override
  void play() => _status.value = VoicePlayerStatus.playing;

  @override
  void pause() => _status.value = VoicePlayerStatus.paused;

  @override
  void setRate(double rate) => this.rate = rate;

  @override
  void dispose() => disposed = true;
}
