// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'ogg_opus_info.dart';
import 'voice_backends.dart';
import 'voice_message_content.dart';
import '../../../l10n/l10n.dart';

/// A finished recording, ready to send.
@immutable
class VoiceDraft {
  const VoiceDraft({
    required this.bytes,
    required this.duration,
    required this.waveform,
  });

  /// The Ogg/Opus file.
  final Uint8List bytes;
  final Duration duration;

  /// In the wire form: 0..[kWaveformMax] per sample.
  final List<int> waveform;
}

enum VoiceRecordingPhase { idle, starting, recording, stopping, failed }

/// Records one voice message for one composer.
///
/// The file is written to the temporary directory while recording, read back
/// into memory when the recording stops, and deleted right away: the upload
/// works from the bytes, and nothing of the recording stays on disk.
class VoiceRecording extends ChangeNotifier {
  VoiceRecording({
    required this._createRecorder,
    required this._directory,
    this.maxLength = const Duration(minutes: 15),
  });

  final VoiceRecorderFactory _createRecorder;
  final Future<Directory> Function() _directory;

  /// Recording stops on its own after this long.
  final Duration maxLength;

  /// Anything shorter is taken for a slip of the mouse and dropped.
  static const minLength = Duration(milliseconds: 700);

  VoiceRecordingPhase _phase = VoiceRecordingPhase.idle;
  VoiceRecorderBackend? _recorder;
  File? _file;
  final _clock = Stopwatch();
  Timer? _ticker;
  String? _error;
  bool _disposed = false;

  /// Counts [cancel]s, so that a [stop] under way returns nothing after one.
  int _discards = 0;

  /// Called with the recording when it reaches [maxLength] on its own.
  void Function(VoiceDraft draft)? onLimitReached;

  VoiceRecordingPhase get phase => _phase;
  bool get isActive =>
      _phase == VoiceRecordingPhase.starting ||
      _phase == VoiceRecordingPhase.recording ||
      _phase == VoiceRecordingPhase.stopping;

  /// How long the recording has been running.
  Duration get elapsed => _clock.elapsed;

  /// Why the last recording failed.
  String? get error => _error;

  /// Starts recording. Does nothing while one is already running.
  Future<void> start() async {
    if (isActive) return;
    _error = null;
    _setPhase(VoiceRecordingPhase.starting);
    try {
      final dir = await _directory();
      await dir.create(recursive: true);
      // Disposed while the directory was being made: dispose() has already
      // let go of everything it knew about, so a recorder opened now would
      // keep the microphone running with nothing left to stop it. From here
      // to the end there is no await, so this is the last chance it changes.
      if (_disposed) return;
      final file = _file = File(
        p.join(dir.path, 'rec-${DateTime.now().microsecondsSinceEpoch}.ogg'),
      );
      final recorder = _recorder = _createRecorder(file.path);
      recorder.start();
      _clock
        ..reset()
        ..start();
      _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (_clock.elapsed >= maxLength) {
          unawaited(_stopAtLimit());
        } else {
          notifyListeners();
        }
      });
      _setPhase(VoiceRecordingPhase.recording);
    } catch (error) {
      debugPrint('Could not start a voice recording: $error');
      await _cleanUp();
      _fail(l10n.couldNotOpenMicrophone);
    }
  }

  Future<void> _stopAtLimit() async {
    final draft = await stop();
    if (draft != null) onLimitReached?.call(draft);
  }

  /// Stops and returns the recording, or null if there is nothing worth
  /// sending (too short, or the microphone delivered nothing).
  Future<VoiceDraft?> stop() async {
    if (_phase != VoiceRecordingPhase.recording) return null;
    _setPhase(VoiceRecordingPhase.stopping);
    _clock.stop();
    _ticker?.cancel();
    final recorder = _recorder;
    final file = _file;
    final discards = _discards;
    try {
      if (recorder == null || file == null) return null;
      await recorder.stop();
      final waveform = await recorder.waveform();
      if (!await file.exists()) {
        if (discards != _discards) return null;
        _fail(l10n.couldNotOpenMicrophone);
        return null;
      }
      final bytes = await file.readAsBytes();
      if (discards != _discards) return null;
      final duration = oggOpusDuration(bytes) ?? _clock.elapsed;
      if (duration < minLength) {
        // Either a slip, or a microphone that never delivered a sample.
        if (_clock.elapsed >= minLength) {
          _fail(l10n.nothingRecordedMicrophoneMuted);
        } else {
          _setPhase(VoiceRecordingPhase.idle);
        }
        return null;
      }
      // Before it counts as idle: until the draft is handed over, the composer
      // must not be pointed at another message.
      await _cleanUp();
      if (discards != _discards) return null;
      _setPhase(VoiceRecordingPhase.idle);
      return VoiceDraft(
        bytes: bytes,
        duration: duration,
        waveform: waveformForWire(waveform),
      );
    } catch (error) {
      if (discards != _discards) return null;
      debugPrint('Could not finish a voice recording: $error');
      _fail(l10n.couldNotFinishRecording);
      return null;
    } finally {
      // Discarding has cleaned up already, and another may be running.
      if (discards == _discards) await _cleanUp();
    }
  }

  /// Stops and throws the recording away.
  Future<void> cancel() async {
    _discards++;
    _clock.stop();
    _ticker?.cancel();
    final recorder = _recorder;
    if (recorder != null && _phase == VoiceRecordingPhase.recording) {
      try {
        await recorder.stop();
      } catch (error) {
        debugPrint('Could not stop a voice recording: $error');
      }
    }
    await _cleanUp();
    _error = null;
    _setPhase(VoiceRecordingPhase.idle);
  }

  /// Clears a failure so the composer shows its normal row again.
  void dismissError() {
    if (_phase != VoiceRecordingPhase.failed) return;
    _error = null;
    _setPhase(VoiceRecordingPhase.idle);
  }

  void _fail(String message) {
    _error = message;
    _setPhase(VoiceRecordingPhase.failed);
  }

  Future<void> _cleanUp() async {
    _ticker?.cancel();
    _ticker = null;
    _recorder?.dispose();
    _recorder = null;
    final file = _file;
    _file = null;
    if (file != null) {
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint('Could not delete ${file.path}: $error');
      }
    }
  }

  void _setPhase(VoiceRecordingPhase phase) {
    if (_disposed) return;
    _phase = phase;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _clock.stop();
    _ticker?.cancel();
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) {
      unawaited(
        recorder.stop().whenComplete(recorder.dispose).catchError((_) {}),
      );
    }
    final file = _file;
    _file = null;
    if (file != null) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 200), () async {
          if (await file.exists()) await file.delete();
        }).catchError((_) {}),
      );
    }
    super.dispose();
  }
}
