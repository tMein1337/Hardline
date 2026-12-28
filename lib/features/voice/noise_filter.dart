// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'voice_prefs_state.dart';

/// Hardline's own noise filter for the microphone, on Windows and Linux.
///
/// WebRTC's suppressor has one strength in the build Hardline ships, the
/// hardest, and what it does is estimate a steady noise floor and subtract
/// it. That thins a voice out and leaves a keyboard alone. This one is
/// RNNoise, a small recurrent network that tells a voice from everything
/// else, run on the microphone after WebRTC's own processing through a
/// Hardline patch in `third_party/flutter_webrtc`
/// (`common/cpp/src/flutter_noise_filter.cc`).
///
/// It takes WebRTC's suppressor's place and does not run after it: two
/// suppressors in a row cost a voice twice. Hence [webRtcSuppression].
///
/// macOS and the browser have none. There Apple's voice processing and the
/// browser do the suppressing, and the settings offer a switch.
class NoiseFilter {
  NoiseFilter._();

  /// Whether this platform has the filter.
  static bool get applies =>
      debugApplies ?? (!kIsWeb && (Platform.isWindows || Platform.isLinux));

  /// Stands in for the platform in tests.
  @visibleForTesting
  static bool? debugApplies;

  /// Whether the filter is what [prefs] ask for here.
  static bool wantedBy(VoicePrefsState prefs) =>
      applies && prefs.noiseSuppressionLevel == NoiseSuppressionLevel.strong;

  /// Whether WebRTC's own suppressor (the browser's, Apple's) is to run.
  static bool webRtcSuppression(VoicePrefsState prefs) =>
      prefs.noiseSuppression && !wantedBy(prefs);

  /// What the filter was last told, and whether it has to be told again
  /// whatever that was: a switch that failed leaves it either way.
  static bool _sent = false;
  static bool _unsure = false;
  static final _holders = <Object>{};
  static final _beside = <Object>{};

  /// [holder], a call, takes the filter for its microphone ([wanted]) or
  /// gives it back.
  ///
  /// The filter is one for the whole process, for every microphone track
  /// there is, and switches within the next 10 ms of sound. So it is on
  /// while any call holds it and off otherwise: a call that asks WebRTC for
  /// its own suppressor must not get both.
  ///
  /// Two calls at once that disagree get both suppressors, on purpose. That
  /// takes the level being changed while a voice channel and a one-to-one
  /// call are both going on: the one-to-one call keeps what it began with
  /// (its microphone cannot be opened again with other settings), and had
  /// WebRTC's suppressor stand down, so without the filter it would have
  /// none. Both cost a little of the voice; neither sends the room.
  static Future<void> hold(Object holder, bool wanted) async {
    if (!applies) return;
    _beside.remove(holder);
    if (wanted) {
      // See [attend].
      _holders
        ..add(holder)
        ..addAll(_beside);
      _beside.clear();
    } else {
      _holders.remove(holder);
    }
    final on = _holders.isNotEmpty;
    // Off is how it starts, and saying so would only wake WebRTC up early.
    if (_sent == on && !_unsure) return;
    _sent = on;
    _unsure = false;
    try {
      await rtc.WebRTC.invokeMethod<Map<Object?, Object?>, Object>(
        'hardlineSetNoiseFilter',
        <String, dynamic>{'enabled': on},
      );
      debugPrint('[voice] noise filter ${on ? 'on' : 'off'}');
    } catch (error) {
      // Said again at the next hold or release, on or off. Until then a
      // microphone may go out without noise suppression, or with both.
      _unsure = true;
      debugPrint('[voice] switching the noise filter failed: $error');
    }
  }

  /// [holder] gives the filter back, at the latest when its call ends.
  static Future<void> release(Object holder) => hold(holder, false);

  /// [call] has its microphone open with WebRTC's own suppressor, and so
  /// does not hold the filter. Until it says otherwise with [hold] or
  /// [release].
  ///
  /// It has to be known all the same. WebRTC's suppressor is one switch for
  /// every microphone too: another call that takes the filter switches it
  /// off under this one, and when that call ends and gives the filter back,
  /// this one would be left with neither. So from the moment another call
  /// takes the filter, this one holds it as well.
  static void attend(Object call) {
    if (applies && !_holders.contains(call)) _beside.add(call);
  }

  /// What the filter has done so far: whether it is on, and how many 10 ms
  /// frames it has filtered and passed over (none, at any rate WebRTC
  /// processes a microphone at). Null where there is none.
  static Future<({bool enabled, int filtered, int skipped})?> state() async {
    if (!applies) return null;
    final answer = await rtc.WebRTC.invokeMethod<Map<Object?, Object?>, Object>(
      'hardlineSetNoiseFilter',
      <String, dynamic>{},
    );
    if (answer == null) return null;
    return (
      enabled: answer['enabled'] == true,
      filtered: (answer['filtered'] as num?)?.toInt() ?? 0,
      skipped: (answer['skipped'] as num?)?.toInt() ?? 0,
    );
  }

  /// Forgets who holds it and what was last sent. For tests.
  @visibleForTesting
  static void debugReset() {
    _sent = false;
    _unsure = false;
    _holders.clear();
    _beside.clear();
  }
}
