// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/audio_devices_provider.dart';
import 'package:hardline/features/voice/voice_prefs_state.dart';

VoiceDeviceAudio Function(VoiceDeviceAudio) _mic(double volume) =>
    (audio) => audio.copyWith(micVolume: volume);

void main() {
  group('VoicePrefsState', () {
    test('round-trips through JSON', () {
      const state = VoicePrefsState(
        selfMuted: true,
        deafened: true,
        inputDevice: AudioDeviceRef(deviceId: 'in-1', label: 'TONOR mic'),
        outputDevice: AudioDeviceRef(deviceId: 'out-1', label: 'Headphones'),
        users: {
          '@bob:example.org': VoiceUserPrefs(
            locallyMuted: true,
            devices: {'PHONE': VoiceDeviceAudio(micVolume: 0.4)},
          ),
        },
      );

      expect(VoicePrefsState.fromJson(state.toJson()), state);
    });

    // The whole point of keying volume by device: one person's laptop mic and
    // desk mic need different gains, and switching between them must not
    // require re-adjusting.
    test('volumes are kept separately per device of the same person', () {
      const state = VoicePrefsState(
        users: {
          '@bob:example.org': VoiceUserPrefs(
            devices: {
              'LAPTOP': VoiceDeviceAudio(micVolume: 1.8),
              'DESKTOP': VoiceDeviceAudio(micVolume: 0.5),
            },
          ),
        },
      );

      expect(state.audioFor('@bob:example.org', 'LAPTOP').micVolume, 1.8);
      expect(state.audioFor('@bob:example.org', 'DESKTOP').micVolume, 0.5);
    });

    // Signing in again makes a new device id for the same person at the same
    // microphone; at 100% they would sound as if nothing had been remembered.
    test('an unknown device starts at the volume last chosen', () {
      const start = VoiceUserPrefs();
      final laptop = start.withDevice('LAPTOP', _mic(1.8));
      final desktop = laptop.withDevice('DESKTOP', _mic(0.5));

      expect(desktop.forDevice('BRAND_NEW').micVolume, 0.5);
      expect(desktop.forDevice('LAPTOP').micVolume, 1.8);
    });

    test('a new device back at 100% stays there', () {
      final prefs = const VoiceUserPrefs()
          .withDevice('OLD', _mic(0.5))
          .withDevice('NEW', _mic(1));

      final read = VoiceUserPrefs.fromJson(
        jsonDecode(jsonEncode(prefs.toJson())),
      );
      expect(read, prefs);
      expect(read.forDevice('OLD').micVolume, 0.5);
      expect(read.forDevice('NEW').micVolume, 1.0);
      expect(read.forDevice('NEXT').micVolume, 1.0);
      expect(read.withDevice('OLD', _mic(0.3)).forDevice('NEW').micVolume, 1.0);
    });

    test('one slider leaves the other connected device alone', () {
      final prefs = const VoiceUserPrefs().withDevice(
        'A',
        _mic(0.5),
        connected: ['A', 'B'],
      );

      expect(prefs.forDevice('A').micVolume, 0.5);
      expect(prefs.forDevice('B').micVolume, 1.0);
      expect(prefs.forDevice('C').micVolume, 0.5);
    });

    // They never stored a device left at 100%, so it looks like a new one.
    test('settings from before leave an unknown device at 100%', () {
      final prefs = VoiceUserPrefs.fromJson({
        'devices': {
          'LAPTOP': {'mic': 1.9, 'screen': 1},
        },
      });

      expect(prefs.forDevice('DESKTOP').micVolume, 1.0);
      expect(
        prefs.withDevice('LAPTOP', _mic(0.4)).forDevice('NEW').micVolume,
        0.4,
      );
    });

    test('the first change to settings from before keeps the other volume', () {
      final prefs = VoiceUserPrefs.fromJson({
        'devices': {
          'A': {'mic': 0.3, 'screen': 1},
        },
      }).withDevice('A', (audio) => audio.copyWith(screenVolume: 0.5));

      expect(
        prefs.forDevice('NEW'),
        const VoiceDeviceAudio(micVolume: 0.3, screenVolume: 0.5),
      );
    });

    // Settings sync compares what is stored: an entry written differently
    // looks like a change made now and wins over a newer one elsewhere.
    test('settings from before are written back as they were', () {
      final stored = {
        'devices': {
          'A': {'mic': 0.5, 'screen': 1.0},
        },
      };
      expect(VoiceUserPrefs.fromJson(stored).toJson(), stored);
    });

    test('a device set back to 100% stays there', () {
      final prefs = const VoiceUserPrefs()
          .withDevice('A', _mic(0.5))
          .withDevice('A', _mic(1))
          .withDevice('B', _mic(0.4));

      expect(prefs.forDevice('A').micVolume, 1.0);
      expect(prefs.forDevice('B').micVolume, 0.4);
    });

    test('a device joining during a drag does not start under the thumb', () {
      final dragging = const VoiceUserPrefs()
          .withDevice('A', _mic(0.7))
          .withDevice('A', _mic(0.05), settled: false);
      expect(dragging.forDevice('B').micVolume, 0.7);

      final released = dragging.withDevice(
        'A',
        _mic(0.8),
        connected: ['A', 'B'],
      );
      expect(released.forDevice('A').micVolume, 0.8);
      expect(released.forDevice('B').micVolume, 0.7);
      expect(released.forDevice('NEW').micVolume, 0.8);
    });

    // Muting is a statement about the person, so it must not be lost when they
    // appear from a device we have never seen.
    test('a local mute applies on every device of that person', () {
      const state = VoicePrefsState(
        users: {'@bob:example.org': VoiceUserPrefs(locallyMuted: true)},
      );

      expect(state.forUser('@bob:example.org').locallyMuted, isTrue);
      expect(state.audioFor('@bob:example.org', 'ANY_DEVICE').micVolume, 1.0);
    });

    // Otherwise the blob grows one entry per person ever met in a call.
    test('a person nothing was chosen for is not written', () {
      const state = VoicePrefsState(
        users: {'@bob:example.org': VoiceUserPrefs()},
      );
      expect(state.toJson()['users'], isEmpty);
    });

    // A hand-edited or corrupted value must not be applied as a 50x gain the
    // moment a call connects.
    test('volumes are clamped at parse time', () {
      final state = VoicePrefsState.fromJson({
        'users': {
          '@loud:example.org': {
            'devices': {
              'D1': {'mic': 50, 'screen': -3},
            },
          },
        },
      });

      expect(state.audioFor('@loud:example.org', 'D1').micVolume, kMaxVolume);
      expect(state.audioFor('@loud:example.org', 'D1').screenVolume, 0.0);
    });

    // v1 stored volumes directly on the user. Those were calibrated against
    // "whichever device that person happened to be on" and cannot be
    // attributed to one, so they are dropped — but the mute still means what
    // it always did.
    test('a v1 blob keeps the mute and drops the unattributable volumes', () {
      final state = VoicePrefsState.fromJson({
        'version': 1,
        'users': {
          '@bob:example.org': {'mic': 0.4, 'screen': 1.5, 'muted': true},
        },
      });

      expect(state.forUser('@bob:example.org').locallyMuted, isTrue);
      expect(state.forUser('@bob:example.org').devices, isEmpty);
    });

    test('a threshold and trim round-trip on the current meter', () {
      final state = const VoicePrefsState().copyWith(
        micThresholdDb: -61,
        micGainDb: 6,
      );
      final back = VoicePrefsState.fromJson(
        jsonDecode(jsonEncode(state.toJson())) as Map<String, Object?>,
      );

      expect(back.micThresholdDb, -61);
      expect(back.micGainDb, 6);
    });

    // Stored before the meter changed scale: a +40 trim from then would pin
    // the new meter to its ceiling and hold the gate and the ring open.
    test('a threshold and trim from the old meter are dropped', () {
      final state = VoicePrefsState.fromJson({
        'version': 2,
        'micThresholdDb': -92,
        'micGainDb': 40,
        'noiseGate': true,
      });

      expect(state.micThresholdDb, kDefaultThresholdDb);
      expect(state.micGainDb, 0);
      expect(state.noiseGate, isTrue, reason: 'the switch means what it did');
    });

    // Windows went from recording at 16 to 48 kHz, where noise reads louder.
    test('a threshold from scale 2 moves up on Windows only', () {
      double read({
        int scale = 2,
        bool echoCancellation = true,
        double threshold = -61,
      }) => VoicePrefsState.fromJson({
        'meterScale': scale,
        'micThresholdDb': threshold,
        'echoCancellation': echoCancellation,
      }).micThresholdDb;

      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(read(), -61 + kWindowsRateShiftDb);
      expect(read(threshold: -31), kMaxThresholdDb);
      expect(read(scale: 3), -61, reason: 'moved already');
      expect(
        read(echoCancellation: false),
        -61,
        reason: 'was recorded at 48 kHz before, too',
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      expect(read(), -61);
    });

    test('malformed JSON degrades to defaults instead of throwing', () {
      final state = VoicePrefsState.fromJson({
        'selfMuted': 'yes',
        'users': 'not a map',
        'inputDevice': 42,
      });

      expect(state.selfMuted, isFalse);
      expect(state.users, isEmpty);
      expect(state.inputDevice, isNull);
    });

    test('unknown users fall back to defaults without null checks', () {
      const state = VoicePrefsState();
      expect(state.forUser('@nobody:example.org'), const VoiceUserPrefs());
    });
  });

  group('the diagnostic log switch', () {
    test('round-trips and defaults to off', () {
      expect(const VoicePrefsState().verboseCallLog, isFalse);

      final on = const VoicePrefsState().copyWith(verboseCallLog: true);
      expect(
        VoicePrefsState.fromJson(
          jsonDecode(jsonEncode(on.toJson())) as Map<String, Object?>,
        ).verboseCallLog,
        isTrue,
      );
    });

    // A diagnostic that a corrupt blob could switch *on* would be a preference
    // nobody chose, printing several lines a second forever.
    test('anything unreadable leaves it off', () {
      expect(
        VoicePrefsState.fromJson(const {
          'verboseCallLog': 'yes',
        }).verboseCallLog,
        isFalse,
      );
      expect(VoicePrefsState.fromJson(const {}).verboseCallLog, isFalse);
    });
  });

  group('micBitrateKbps', () {
    test('defaults to 128 kbit/s, also for settings saved before it', () {
      expect(const VoicePrefsState().micBitrateKbps, 128);
      expect(VoicePrefsState.fromJson({'version': 2}).micBitrateKbps, 128);
    });

    test('round-trips every offered value', () {
      for (final kbps in kMicBitrateChoicesKbps) {
        final state = VoicePrefsState(micBitrateKbps: kbps);
        final back = VoicePrefsState.fromJson(
          jsonDecode(jsonEncode(state.toJson())) as Map<String, Object?>,
        );
        expect(back.micBitrateKbps, kbps);
        expect(back, state);
      }
    });

    // A value the settings do not offer could not be shown as selected.
    test('drops values that are not offered', () {
      for (final raw in <Object?>[5, 500, 64.5, '96', null]) {
        expect(
          VoicePrefsState.fromJson({'micBitrateKbps': raw}).micBitrateKbps,
          kDefaultMicBitrateKbps,
        );
      }
    });
  });

  group('app volume', () {
    test('is unchanged by default and survives being stored', () {
      expect(VoicePrefsState.fromJson({'version': 2}).appVolume, 1.0);
      const state = VoicePrefsState(appVolume: 0.35);
      expect(VoicePrefsState.fromJson(state.toJson()), state);
      expect(state == const VoicePrefsState(), isFalse);
    });

    test('a corrupted value cannot get loud', () {
      expect(VoicePrefsState.fromJson({'appVolume': 50}).appVolume, kMaxVolume);
      expect(VoicePrefsState.fromJson({'appVolume': -1}).appVolume, 0.0);
      expect(VoicePrefsState.fromJson({'appVolume': 'x'}).appVolume, 1.0);
    });

    test('multiplies the volume of a person, up to the limit', () {
      const half = VoicePrefsState(appVolume: 0.5);
      expect(half.playbackVolume(1.4), closeTo(0.7, 0.001));
      const boosted = VoicePrefsState(appVolume: 1.5);
      expect(boosted.playbackVolume(2), kMaxVolume);
      expect(const VoicePrefsState(appVolume: 0).playbackVolume(2), 0);
      // A browser stops at 100%, for a person before the app's volume too.
      expect(half.playbackVolume(2, max: 1), 0.5);
      expect(boosted.playbackVolume(1, max: 1), 1);
    });
  });

  group('microphone processing', () {
    test('is all on by default, also for settings saved before it', () {
      for (final state in [
        const VoicePrefsState(),
        VoicePrefsState.fromJson({'version': 2}),
      ]) {
        expect(state.echoCancellation, isTrue);
        expect(state.noiseSuppression, isTrue);
        expect(state.autoGainControl, isTrue);
        expect(state.highPassFilter, isTrue);
      }
    });

    test('round-trips each switch on its own', () {
      final states = [
        const VoicePrefsState(echoCancellation: false),
        const VoicePrefsState(noiseSuppression: false),
        const VoicePrefsState(autoGainControl: false),
        const VoicePrefsState(highPassFilter: false),
      ];
      for (final state in states) {
        final back = VoicePrefsState.fromJson(
          jsonDecode(jsonEncode(state.toJson())) as Map<String, Object?>,
        );
        expect(back, state);
        expect(back.hashCode, state.hashCode);
      }
      // Each differs from the default, so none of them was dropped.
      for (final state in states) {
        expect(state, isNot(const VoicePrefsState()));
      }
    });

    // Only an explicit false switches one off: garbage keeps the default.
    test('reads anything but false as on', () {
      final state = VoicePrefsState.fromJson(const {
        'echoCancellation': 'no',
        'noiseSuppression': 0,
        'autoGainControl': null,
        'highPassFilter': false,
      });
      expect(state.echoCancellation, isTrue);
      expect(state.noiseSuppression, isTrue);
      expect(state.autoGainControl, isTrue);
      expect(state.highPassFilter, isFalse);
    });
  });

  group('resolveDevice', () {
    const tonor = AudioDeviceRef(deviceId: 'id-a', label: 'TONOR TD510');
    const cable = AudioDeviceRef(deviceId: 'id-b', label: 'CABLE Output');

    test('matches on device id', () {
      expect(resolveDevice(tonor, [cable, tonor]), tonor);
    });

    // A device moved to another USB port keeps its name but not its id.
    // Without this the user would be silently thrown back onto whatever
    // enumerates first, which is the bug this whole feature exists to fix.
    test('falls back to matching on label when the id changed', () {
      const movedTonor = AudioDeviceRef(
        deviceId: 'id-new',
        label: 'TONOR TD510',
      );
      expect(resolveDevice(tonor, [cable, movedTonor]), movedTonor);
    });

    test('returns null when the device is gone entirely', () {
      expect(resolveDevice(tonor, [cable]), isNull);
    });

    test('returns null when nothing was remembered', () {
      expect(resolveDevice(null, [cable]), isNull);
    });
  });
}
