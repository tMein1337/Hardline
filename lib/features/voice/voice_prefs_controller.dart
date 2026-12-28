// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/setting_stored.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/login_state_provider.dart';
import 'push_to_talk.dart';
import 'voice_prefs_state.dart';

/// Namespaced by Matrix user id.
///
/// The theme's flat key is fine because a theme belongs to the machine. These
/// belong to the *account*: a shared computer, or simply logging in as someone
/// else, must not inherit another person's per-user volumes and mutes.
String _prefsKeyFor(String userId) => 'voice_prefs_v1:$userId';

/// Owns the voice settings and persists them.
///
/// Structurally a copy of `ThemeController`: read synchronously from the
/// preferences injected in `main()`, write after updating state, and treat any
/// unreadable value as "use defaults" rather than letting it propagate.
class VoicePrefsController extends Notifier<VoicePrefsState> {
  @override
  VoicePrefsState build() {
    // loginStateProvider, not clientProvider: the Client instance never changes
    // for the life of the app, so watching it would pin this to whatever was
    // true before login — namely no user id, and therefore no settings, forever.
    ref.watch(loginStateProvider);

    final userId = ref.watch(clientProvider).userID;
    if (userId == null) return const VoicePrefsState.empty();

    final raw = ref.watch(prefsProvider).getString(_prefsKeyFor(userId));
    if (raw == null) return const VoicePrefsState.empty();

    try {
      return VoicePrefsState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (error, stack) {
      debugPrint('Ignoring unreadable voice prefs: $error\n$stack');
      return const VoicePrefsState.empty();
    }
  }

  Future<void> setInputDevice(AudioDeviceRef? device) =>
      _persist(state.copyWith(inputDevice: device));

  Future<void> setOutputDevice(AudioDeviceRef? device) =>
      _persist(state.copyWith(outputDevice: device));

  Future<void> setSelfMuted(bool muted) =>
      _persist(state.copyWith(selfMuted: muted));

  Future<void> setDeafened(bool deafened) =>
      _persist(state.copyWith(deafened: deafened));

  Future<void> setShareSystemAudio(bool share) =>
      _persist(state.copyWith(shareSystemAudio: share));

  Future<void> setShareAllProgramsAudio(bool share) =>
      _persist(state.copyWith(shareAllProgramsAudio: share));

  Future<void> setAskAudioWhenSharing(bool ask) =>
      _persist(state.copyWith(askAudioWhenSharing: ask));

  Future<void> setVerboseCallLog(bool verbose) =>
      _persist(state.copyWith(verboseCallLog: verbose));

  Future<void> setDoubleClickToJoin(bool enabled) =>
      _persist(state.copyWith(doubleClickToJoin: enabled));

  Future<void> setCallSounds(bool enabled) =>
      _persist(state.copyWith(callSounds: enabled));

  Future<void> setParticipantSounds(bool enabled) =>
      _persist(state.copyWith(participantSounds: enabled));

  Future<void> setControlSounds(bool enabled) =>
      _persist(state.copyWith(controlSounds: enabled));

  /// How loud the whole app plays. [commit] as for [setUserMicVolume].
  Future<void> setAppVolume(double volume, {bool commit = true}) => _persist(
    state.copyWith(appVolume: volume.clamp(0.0, kMaxVolume)),
    write: commit,
  );

  /// Where the microphone stops being background noise.
  ///
  /// Written on every change rather than deferred to `onChangeEnd` like the
  /// volume sliders: the sampler reads this on its next tick, so the meter and
  /// the ring follow the thumb while it is being dragged. That immediacy is
  /// the whole way anybody can tell where to put the breakpoint.
  Future<void> setMicThresholdDb(double db) => _persist(
    state.copyWith(micThresholdDb: db.clamp(kMinThresholdDb, kMaxThresholdDb)),
  );

  /// Trims the microphone *reading*, not the audio.
  Future<void> setMicGainDb(double db) =>
      _persist(state.copyWith(micGainDb: db.clamp(0.0, kMaxMicGainDb)));

  Future<void> setNoiseGate(bool gate) =>
      _persist(state.copyWith(noiseGate: gate));

  Future<void> setPushToTalk(bool enabled) =>
      _persist(state.copyWith(pushToTalk: enabled));

  /// Zero unbinds.
  Future<void> setPushToTalkKey(int key) =>
      _persist(state.copyWith(pushToTalkKey: key));

  /// Ignores anything [kPushToTalkReleaseChoicesMs] does not offer.
  Future<void> setPushToTalkReleaseMs(int ms) async {
    if (!kPushToTalkReleaseChoicesMs.contains(ms)) return;
    await _persist(state.copyWith(pushToTalkReleaseMs: ms));
  }

  /// Ignores anything [kMicBitrateChoicesKbps] does not offer.
  Future<void> setMicBitrateKbps(int kbps) async {
    if (!kMicBitrateChoicesKbps.contains(kbps)) return;
    await _persist(state.copyWith(micBitrateKbps: kbps));
  }

  Future<void> setEchoCancellation(bool enabled) =>
      _persist(state.copyWith(echoCancellation: enabled));

  Future<void> setNoiseSuppression(bool enabled) =>
      _persist(state.copyWith(noiseSuppression: enabled));

  Future<void> setNoiseSuppressionLevel(NoiseSuppressionLevel level) =>
      _persist(
        state.copyWith(
          noiseSuppression: level != NoiseSuppressionLevel.off,
          // Off keeps which of the two it was, for switching it back on
          // where there is only a switch.
          strongNoiseSuppression: level == NoiseSuppressionLevel.off
              ? null
              : level == NoiseSuppressionLevel.strong,
        ),
      );

  Future<void> setAutoGainControl(bool enabled) =>
      _persist(state.copyWith(autoGainControl: enabled));

  Future<void> setHighPassFilter(bool enabled) =>
      _persist(state.copyWith(highPassFilter: enabled));

  /// [commit] false while a slider is being dragged: state updates so audio
  /// follows the thumb, but the write is deferred to `onChangeEnd`.
  ///
  /// This is the one deliberate departure from `ThemeController._persist`,
  /// which always writes because every change it makes is a discrete click.
  ///
  /// Volumes take a [deviceId] because they calibrate one particular
  /// microphone; new devices of the person start at the latest one.
  /// [connected] are all devices the person is in the call with — see
  /// [VoiceUserPrefs.withDevice].
  Future<void> setUserMicVolume(
    String userId,
    String deviceId,
    double volume, {
    Iterable<String> connected = const [],
    bool commit = true,
  }) => _updateUser(
    userId,
    (prefs) => prefs.withDevice(
      deviceId,
      (audio) => audio.copyWith(micVolume: volume.clamp(0.0, kMaxVolume)),
      connected: connected,
      settled: commit,
    ),
    commit: commit,
  );

  Future<void> setUserScreenVolume(
    String userId,
    String deviceId,
    double volume, {
    Iterable<String> connected = const [],
    bool commit = true,
  }) => _updateUser(
    userId,
    (prefs) => prefs.withDevice(
      deviceId,
      (audio) => audio.copyWith(screenVolume: volume.clamp(0.0, kMaxVolume)),
      connected: connected,
      settled: commit,
    ),
    commit: commit,
  );

  /// Muting is per person, not per device: it says "I do not want to hear this
  /// human", which does not stop being true when they switch machines.
  Future<void> setUserLocallyMuted(String userId, bool muted) =>
      _updateUser(userId, (prefs) => prefs.copyWith(locallyMuted: muted));

  Future<void> _updateUser(
    String userId,
    VoiceUserPrefs Function(VoiceUserPrefs) update, {
    bool commit = true,
  }) {
    final users = {...state.users};
    final next = update(users[userId] ?? const VoiceUserPrefs());
    // Keep the map sparse: an entry back at its defaults is dropped rather
    // than stored, so resetting someone actually shrinks the blob.
    if (next.isDefault) {
      users.remove(userId);
    } else {
      users[userId] = next;
    }
    return _persist(state.copyWith(users: users), write: commit);
  }

  Future<void> _persist(VoicePrefsState next, {bool write = true}) async {
    // State first so the change is audible immediately; the write can lag.
    state = next;
    if (!write) return;

    final userId = ref.read(clientProvider).userID;
    if (userId == null) return;
    await ref
        .read(prefsProvider)
        .setString(_prefsKeyFor(userId), jsonEncode(next.toJson()));
    settingStored.value++;
  }
}

final voicePrefsProvider =
    NotifierProvider<VoicePrefsController, VoicePrefsState>(
      VoicePrefsController.new,
    );
