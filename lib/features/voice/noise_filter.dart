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

  /// What suppresses the noise of the microphone [prefs] describe.
  static MicSuppression suppressionOf(VoicePrefsState prefs) => wantedBy(prefs)
      ? MicSuppression.filter
      : prefs.noiseSuppression
      ? MicSuppression.webRtc
      : MicSuppression.none;

  /// What the filter was last told, and whether it has to be told again
  /// whatever that was: a switch that failed leaves it either way.
  static bool _sent = false;
  static bool _unsure = false;

  /// The calls with a microphone that is to be suppressed, and how.
  static final _mics = <Object, _Mic>{};

  /// [call] opens its microphone, or opens it again, suppressed [by].
  ///
  /// The filter is one for the whole process, for every microphone there
  /// is, and switches within the next 10 ms of sound. So is WebRTC's
  /// suppressor: what the microphone opened last asked for holds for all of
  /// them, and may be applied again whenever a call renegotiates. A lone call
  /// gets exactly what it asks for. Two at once, a voice channel and a
  /// one-to-one call, can disagree, because the one-to-one call keeps what
  /// it began with (its microphone cannot be opened again with other
  /// settings). Then no microphone may be left with neither:
  ///
  /// - While any call runs on the filter, it is on.
  /// - A call on WebRTC's suppressor beside one on the filter may have lost
  ///   it, and may lose it again. The filter stays on for it, also after the
  ///   other call has ended: until this one ends too, or a microphone is
  ///   opened with WebRTC's suppressor when no call runs on the filter any
  ///   more, which switches it on for all of them.
  ///
  /// That can run both suppressors over a voice for a while, which costs a
  /// little of it. Neither sends the room.
  ///
  /// [reopened] is whether the microphone really is opened now. A change
  /// that waits for it (a muted microphone opens again when it is unmuted)
  /// or needs none (off to strong) has not told WebRTC anything yet.
  static Future<void> open(
    Object call,
    MicSuppression by, {
    bool reopened = true,
  }) {
    if (!applies) return Future.value();
    switch (by) {
      case MicSuppression.filter:
        _mics.updateAll(
          (_, mic) => mic == _Mic.suppressed ? _Mic.exposed : mic,
        );
        _mics[call] = _Mic.filtered;
      case MicSuppression.webRtc:
        final beside = _mics.entries.any(
          (other) => other.key != call && other.value == _Mic.filtered,
        );
        if (beside) {
          _mics[call] = _Mic.exposed;
        } else if (reopened) {
          _mics.updateAll((_, _) => _Mic.suppressed);
          _mics[call] = _Mic.suppressed;
        } else if (_mics[call] != _Mic.exposed) {
          _mics[call] = _Mic.suppressed;
        }
      case MicSuppression.none:
        // Nothing to lose. (That it switches WebRTC's suppressor off under a
        // call beside it is older than the filter, and not for the filter
        // to mend: it would run on this microphone too.)
        _mics.remove(call);
    }
    return _tell();
  }

  /// [call] has closed its microphone: it is over.
  static Future<void> close(Object call) {
    if (!applies) return Future.value();
    _mics.remove(call);
    return _tell();
  }

  static Future<void> _tell() async {
    final on = _mics.values.any((mic) => mic != _Mic.suppressed);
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
      // Said again the next time a microphone opens or closes, on or off.
      // Until then one may go out without noise suppression, or with both.
      _unsure = true;
      debugPrint('[voice] switching the noise filter failed: $error');
    }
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

  /// Forgets the calls and what was last sent. For tests.
  @visibleForTesting
  static void debugReset() {
    _sent = false;
    _unsure = false;
    _mics.clear();
  }
}

/// What takes the noise out of a microphone.
enum MicSuppression {
  /// Hardline's own filter, with WebRTC's suppressor asked to stand down.
  filter,

  /// WebRTC's suppressor.
  webRtc,

  /// Nothing.
  none,
}

/// A microphone as the filter has to see it.
enum _Mic {
  /// Runs on the filter.
  filtered,

  /// Runs on WebRTC's suppressor.
  suppressed,

  /// Asked for WebRTC's suppressor, beside a call that had it stand down.
  exposed,
}
