// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'wayland_screencast.dart';

/// The sound of a screen or window shared through flutter_webrtc's own
/// capturer, on Windows and on Linux with X11.
///
/// Started apart from the picture, through a Hardline patch in
/// `third_party/flutter_webrtc`, for the reason [WaylandScreencast.startAudio]
/// gives: the sound has to carry the microphone's processing switches, and be
/// started again when they change.
class LoopbackAudio {
  LoopbackAudio._();

  /// Whether the sound comes from here. macOS records it with the picture.
  static bool get applies =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux);

  /// Starts the sound of [sourceId], in place of any already running.
  ///
  /// Answers with a local stream with one audio track. Null when there is
  /// none to be had, which is ordinary: the share goes on without it. A window
  /// closed since has none either.
  static Future<rtc.MediaStream?> start(
    String sourceId, {
    required bool echoCancellation,
    required bool noiseSuppression,
    required bool autoGainControl,
    required bool highPassFilter,
  }) async {
    final answer = await rtc.WebRTC.invokeMethod<Map<Object?, Object?>, Object>(
      'hardlineStartLoopbackAudio',
      <String, dynamic>{
        'sourceId': sourceId,
        'echoCancellation': echoCancellation,
        'noiseSuppression': noiseSuppression,
        'autoGainControl': autoGainControl,
        'highPassFilter': highPassFilter,
      },
    );
    return answer == null ? null : localAudioStream(answer.cast());
  }

  /// Stops the recording behind the track [trackId], when it started too late
  /// or could not be sent. It stops by itself with the picture. One started
  /// since goes on.
  static Future<void> stop(String trackId) async {
    if (!applies) return;
    await rtc.WebRTC.invokeMethod<void, Object>(
      'hardlineStopLoopbackAudio',
      <String, dynamic>{'trackId': trackId},
    );
  }
}
