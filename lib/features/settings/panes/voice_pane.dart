// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/browser_media.dart'
    if (dart.library.js_interop) '../../../core/platform/browser_media_web.dart';
import '../../../theme/theme_context.dart';
import '../../phone/phone_layout.dart';
import '../../voice/audio_devices_provider.dart';
import '../../hotkeys/hotkey.dart';
import '../../overlay/overlay_channel.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/noise_filter.dart';
import '../../voice/push_to_talk.dart';
import '../../voice/push_to_talk_provider.dart';
import '../../voice/voice_prefs_controller.dart';
import '../../voice/voice_prefs_state.dart';
import '../../voice/wayland_screencast.dart';
import '../../voice/widgets/call_person_card.dart';
import '../../voice/widgets/mic_level_meter.dart';
import '../widgets/hotkey_row.dart';
import '../widgets/mouse_hotkey_clash.dart';
import '../widgets/settings_layout.dart';
import '../widgets/settings_menu_button.dart';
import 'call_view_settings.dart';
import '../../../l10n/l10n.dart';

/// Voice & video settings: which microphone to capture and where to play.
///
/// This is not a nicety. livekit_client picks the *first enumerated* device
/// rather than the operating system default, which on Windows is regularly a
/// virtual cable — audio then goes to and comes from somewhere the user is not,
/// while every other part of the stack reports success. Being able to choose,
/// and having that choice remembered, is what makes calls work at all on a
/// machine with more than one sound device.
class VoicePane extends ConsumerWidget {
  const VoicePane({super.key});

  /// Stores a processing switch, then applies it to the call in progress.
  static Future<void> _setProcessing(
    WidgetRef ref,
    Future<void> Function(VoicePrefsController prefs) change,
  ) async {
    await change(ref.read(voicePrefsProvider.notifier));
    await ref.read(callControllerProvider).applyMicProcessing();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(audioDevicesProvider);
    final prefs = ref.watch(voicePrefsProvider);
    // A phone has no keyboard to hold, no mouse to double-click with, and
    // its call has no bars to hide: those rows go rather than sit there doing
    // nothing. Output and sharing go by what the browser can do, not by the
    // layout: a desktop browser in a narrow window is laid out like a phone
    // and still shares and picks outputs, while iPhone browsers do neither.
    final phone = isPhoneLayout(context);
    final chooseOutput = browserCanChooseAudioOutput();
    final share = browserCanShareScreen();

    List<Widget> more(List<Widget> children) => [
      const SizedBox(height: 16),
      SettingsMore(
        key: const Key('voice_more'),
        label: l10n.barsHiddenVideoVideo,
        children: [if (!phone) const InCallMoreSettings(), ...children],
      ),
    ];

    return SettingsPane(
      title: l10n.voiceVideo,
      description: l10n.devicesHowCallsLook,
      children: [
        devices.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => SettingsCard(
            child: Text(
              l10n.couldNotReadAudio(error),
              style: context.text.subtitle,
            ),
          ),
          data: (data) => SettingsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DeviceSection(
                  label: l10n.microphone,
                  icon: Icons.mic,
                  devices: data.inputs.items,
                  selected: resolveDevice(prefs.inputDevice, data.inputs.items),
                  onChanged: (device) async {
                    await ref
                        .read(voicePrefsProvider.notifier)
                        .setInputDevice(device);
                    await ref.read(callControllerProvider).applyAudioDevices();
                  },
                ),
                if (chooseOutput) ...[
                  const SizedBox(height: 16),
                  _DeviceSection(
                    label: l10n.output,
                    icon: Icons.headphones,
                    devices: data.outputs.items,
                    selected: resolveDevice(
                      prefs.outputDevice,
                      data.outputs.items,
                    ),
                    onChanged: (device) async {
                      await ref
                          .read(voicePrefsProvider.notifier)
                          .setOutputDevice(device);
                      await ref
                          .read(callControllerProvider)
                          .applyAudioDevices();
                    },
                  ),
                ],
                if (browserCanSetVolume()) ...[
                  const SizedBox(height: 16),
                  const _AppVolume(),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        SettingsLabel(l10n.microphoneBreakpoint),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MicLevelMeter(thresholdDb: prefs.micThresholdDb),
              const SizedBox(height: 12),
              SettingsHint(
                // One sentence. This was six lines, which is longer than
                // anybody reads from a tooltip that appeared under their
                // pointer — the rest of it is on the page below, where it can
                // be read at leisure instead of raced.
                message: l10n.movesReadingNotVoice,
                child: Row(
                  children: [
                    SizedBox(
                      width: 74,
                      child: Text(l10n.gain, style: context.text.subtitle),
                    ),
                    Expanded(
                      child: Slider(
                        value: prefs.micGainDb.clamp(0.0, kMaxMicGainDb),
                        max: kMaxMicGainDb,
                        divisions: kMaxMicGainDb.round(),
                        label: '+${prefs.micGainDb.round()} dB',
                        onChanged: (value) => ref
                            .read(voicePrefsProvider.notifier)
                            .setMicGainDb(value),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 56,
                      child: Text(
                        '+${prefs.micGainDb.round()} dB',
                        style: context.text.messageBody,
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SettingsHint(
                message: l10n.whereStopBeingBackground,
                child: Row(
                  children: [
                    SizedBox(
                      width: 74,
                      child: Text(
                        l10n.breakpoint,
                        style: context.text.subtitle,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: prefs.micThresholdDb.clamp(
                          kMinThresholdDb,
                          kMaxThresholdDb,
                        ),
                        min: kMinThresholdDb,
                        max: kMaxThresholdDb,
                        // One decibel a step. Finer would be false precision on a
                        // reading taken from FFT bands, which is relative and
                        // not calibrated.
                        divisions: (kMaxThresholdDb - kMinThresholdDb).round(),
                        label: '${prefs.micThresholdDb.round()} dB',
                        onChanged: (value) => ref
                            .read(voicePrefsProvider.notifier)
                            .setMicThresholdDb(value),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 56,
                      child: Text(
                        '${prefs.micThresholdDb.round()} dB',
                        style: context.text.messageBody,
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
              const SettingsDivider(),
              SettingsSwitchTile(
                contentPadding: EdgeInsets.zero,
                value: prefs.noiseGate,
                title: l10n.stopSendingAudioBelow,
                // Kept on the page rather than moved to a hover. Everything
                // else here explains a control; this one says what happens if
                // you get it wrong, and being inaudible is the one failure you
                // cannot notice from this end.
                subtitle: l10n.setTooHighPeopleStop,
                details: l10n.keyboardNoiseFanBreathing,
                onChanged: (value) =>
                    ref.read(voicePrefsProvider.notifier).setNoiseGate(value),
              ),
            ],
          ),
        ),
        // On a phone only while it is on, to switch it off: switched on in a
        // wide window, it would otherwise keep the microphone silent with no
        // way back from here.
        if (!phone || prefs.pushToTalk) ...[
          const SizedBox(height: 24),
          SettingsLabel(l10n.pushToTalk),
          const _PushToTalkSettings(),
        ],
        const SizedBox(height: 24),
        SettingsLabel(l10n.microphoneQuality),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsChoice<int>(
                key: const Key('voice_mic_bitrate'),
                values: kMicBitrateChoicesKbps,
                selected: prefs.micBitrateKbps,
                labelOf: (kbps) => '$kbps kbit/s',
                onChanged: (kbps) => ref
                    .read(voicePrefsProvider.notifier)
                    .setMicBitrateKbps(kbps),
              ),
              _NextCallHint(selectedKbps: prefs.micBitrateKbps),
              const SizedBox(height: 12),
              Text(l10n.howMuchVoiceSent, style: context.text.timestamp),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SettingsLabel(l10n.microphoneProcessing),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSwitchTile(
                key: const Key('voice_echo_cancellation'),
                value: prefs.echoCancellation,
                title: l10n.echoCancellation,
                // The one switch whose failure lands on everybody else: they
                // hear themselves. Said on the page, not behind "more".
                subtitle: l10n.keepOnWithSpeakers,
                onChanged: (value) => _setProcessing(
                  ref,
                  (prefs) => prefs.setEchoCancellation(value),
                ),
              ),
              if (NoiseFilter.applies)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: SettingsRow(
                    title: l10n.noiseSuppression,
                    trailing: SettingsChoice<NoiseSuppressionLevel>(
                      key: const Key('voice_noise_suppression_level'),
                      compact: true,
                      values: NoiseSuppressionLevel.values,
                      selected: prefs.noiseSuppressionLevel,
                      labelOf: (level) => switch (level) {
                        NoiseSuppressionLevel.off => l10n.off,
                        NoiseSuppressionLevel.standard =>
                          l10n.noiseSuppressionStandard,
                        NoiseSuppressionLevel.strong =>
                          l10n.noiseSuppressionStrong,
                      },
                      onChanged: (level) => _setProcessing(
                        ref,
                        (prefs) => prefs.setNoiseSuppressionLevel(level),
                      ),
                    ),
                  ),
                )
              else
                SettingsSwitchTile(
                  key: const Key('voice_noise_suppression'),
                  value: prefs.noiseSuppression,
                  title: l10n.noiseSuppression,
                  onChanged: (value) => _setProcessing(
                    ref,
                    (prefs) => prefs.setNoiseSuppression(value),
                  ),
                ),
              SettingsSwitchTile(
                key: const Key('voice_auto_gain'),
                value: prefs.autoGainControl,
                title: l10n.automaticVolume,
                onChanged: (value) => _setProcessing(
                  ref,
                  (prefs) => prefs.setAutoGainControl(value),
                ),
              ),
              // Browsers take no high-pass constraint.
              if (!kIsWeb)
                SettingsSwitchTile(
                  key: const Key('voice_high_pass'),
                  value: prefs.highPassFilter,
                  title: l10n.filterOutRumble,
                  onChanged: (value) => _setProcessing(
                    ref,
                    (prefs) => prefs.setHighPassFilter(value),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: SettingsDetails(
                  NoiseFilter.applies
                      ? '${l10n.noiseSuppressionStrongDetails} '
                            '${l10n.micProcessingDetails}'
                      : l10n.micProcessingDetails,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SettingsLabel(l10n.call2),
        InCallSettings(camerasOnly: phone),
        // Outside "more": whether a call makes a sound is
        // something people look for, not a detail.
        const SizedBox(height: 24),
        SettingsLabel(l10n.sounds),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            children: [
              SettingsSwitchTile(
                value: prefs.callSounds,
                title: l10n.playSoundWhenJoin,
                subtitle: l10n.alsoWhenCallDrops,
                onChanged: (value) =>
                    ref.read(voicePrefsProvider.notifier).setCallSounds(value),
              ),
              const SettingsDivider(),
              SettingsSwitchTile(
                value: prefs.participantSounds,
                title: l10n.playSoundWhenOthers,
                subtitle: l10n.quieterOneNeverWhile,
                onChanged: (value) => ref
                    .read(voicePrefsProvider.notifier)
                    .setParticipantSounds(value),
              ),
              const SettingsDivider(),
              SettingsSwitchTile(
                value: prefs.controlSounds,
                title: l10n.playSoundWhenMute,
                subtitle: l10n.whenSwitchThemBack,
                onChanged: (value) => ref
                    .read(voicePrefsProvider.notifier)
                    .setControlSounds(value),
              ),
            ],
          ),
        ),
        ...more([
          if (share) ...[
            const SizedBox(height: 24),
            SettingsLabel(l10n.screenSharing),
            SettingsCard(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              // On Wayland there is no one program to take the sound of, so
              // everything but Hardline goes out: a setting of its own, which
              // says so. In a browser it is the browser that offers the sound
              // of a tab or the system, so the switch only says whether to ask.
              child: kIsWeb
                  ? SettingsSwitchTile(
                      key: const Key('voice_ask_share_audio'),
                      value: prefs.askAudioWhenSharing,
                      title: l10n.askAudioWhenSharing,
                      subtitle: l10n.askAudioWhenSharingHint,
                      onChanged: (value) => ref
                          .read(voicePrefsProvider.notifier)
                          .setAskAudioWhenSharing(value),
                    )
                  : WaylandScreencast.applies
                  ? SettingsSwitchTile(
                      value: prefs.shareAllProgramsAudio,
                      title: l10n.shareAllProgramsAudioWhen,
                      subtitle: l10n.sendsAudioAllPrograms,
                      onChanged: (value) => ref
                          .read(voicePrefsProvider.notifier)
                          .setShareAllProgramsAudio(value),
                    )
                  : SettingsSwitchTile(
                      value: prefs.shareSystemAudio,
                      title: l10n.shareSystemAudioWhen,
                      subtitle: l10n.sendsAudioWhatShare,
                      onChanged: (value) => ref
                          .read(voicePrefsProvider.notifier)
                          .setShareSystemAudio(value),
                    ),
            ),
          ],

          if (!phone) ...[
            const SizedBox(height: 24),
            SettingsLabel(l10n.joining),
            SettingsCard(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: SettingsSwitchTile(
                value: prefs.doubleClickToJoin,
                title: l10n.doubleClickChannelJoin,
                subtitle: l10n.onlyWhenCallRunning,
                onChanged: (value) => ref
                    .read(voicePrefsProvider.notifier)
                    .setDoubleClickToJoin(value),
              ),
            ),
          ],

          const SizedBox(height: 24),
          SettingsLabel(l10n.diagnostics),
          SettingsCard(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: SettingsSwitchTile(
              value: prefs.verboseCallLog,
              onChanged: (value) => ref
                  .read(voicePrefsProvider.notifier)
                  .setVerboseCallLog(value),
              title: l10n.logCallConnectionDetails,
              // On the page rather than behind a hover, because somebody reads
              // this while a call is already refusing to connect — which is
              // exactly when a control whose meaning is hidden is no use.
              subtitle: l10n.forCallThatWillNotConnect,
              details: l10n.printsWhatCallServer,
            ),
          ),
        ]),
      ],
    );
  }
}

/// How loud Hardline plays everything. Hidden where the browser keeps every
/// sound at full volume (iPhone and iPad).
class _AppVolume extends ConsumerWidget {
  const _AppVolume();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final volume = ref
        .watch(voicePrefsProvider.select((prefs) => prefs.appVolume))
        .clamp(0.0, kVolumeSliderMax);
    final notifier = ref.read(voicePrefsProvider.notifier);
    String percent(double value) => '${(value * 100).round()}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.volume_up, size: 16, color: context.colors.textMuted),
            const SizedBox(width: 6),
            Text(l10n.appVolume.toUpperCase(), style: context.text.fieldLabel),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Semantics(
                label: l10n.appVolume,
                child: Slider(
                  key: const Key('voice_app_volume'),
                  value: volume,
                  max: kVolumeSliderMax,
                  semanticFormatterCallback: percent,
                  // Heard while dragging, stored when let go.
                  onChanged: (value) =>
                      notifier.setAppVolume(snapVolume(value), commit: false),
                  onChangeEnd: (value) =>
                      notifier.setAppVolume(snapVolume(value)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 56,
              child: Text(
                percent(volume),
                style: context.text.messageBody,
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
        Text(l10n.appVolumeHint, style: context.text.timestamp),
      ],
    );
  }
}

class _DeviceSection extends StatelessWidget {
  const _DeviceSection({
    required this.label,
    required this.icon,
    required this.devices,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final IconData icon;
  final List<AudioDeviceRef> devices;
  final AudioDeviceRef? selected;
  final ValueChanged<AudioDeviceRef?> onChanged;

  String _labelOf(String? deviceId) {
    if (deviceId == null) return l10n.systemDefault;
    final device = devices.firstWhere(
      (d) => d.deviceId == deviceId,
      orElse: () => selected!,
    );
    return device.label.isEmpty ? device.deviceId : device.label;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: colors.textMuted),
            const SizedBox(width: 6),
            Text(label.toUpperCase(), style: context.text.fieldLabel),
          ],
        ),
        const SizedBox(height: 6),
        if (devices.isEmpty && kIsWeb)
          // Not "none found": the browser has not named them yet.
          Text(l10n.devicesAfterPermission, style: context.text.subtitle)
        else if (devices.isEmpty)
          Text(
            l10n.noLabelDeviceFound(label),
            style: context.text.subtitle.copyWith(color: colors.voiceError),
          )
        else
          // By device id rather than the object: the list is rebuilt on every
          // hotplug. Null is the system default, a real entry so that one can
          // go back to it.
          SettingsMenuButton<String?>(
            key: ValueKey('settings_device_$label'),
            expanded: true,
            values: [null, for (final device in devices) device.deviceId],
            selected: selected?.deviceId,
            labelOf: _labelOf,
            onChanged: (deviceId) => onChanged(
              deviceId == null
                  ? null
                  : devices.firstWhere((d) => d.deviceId == deviceId),
            ),
          ),
      ],
    );
  }
}

/// Push to talk: the switch, the key, and how long the microphone stays open
/// after it.
///
/// The key row is the same field the hotkeys use, told to take one key or a
/// mouse button instead of a chord. Push to talk takes nothing from other
/// programs, so the chord rules — a modifier required, no bare letters — have
/// no reason to apply.
class _PushToTalkSettings extends ConsumerWidget {
  const _PushToTalkSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(voicePrefsProvider);
    final binder = ref.watch(pushToTalkBinderProvider);
    final notifier = ref.read(voicePrefsProvider.notifier);
    final clash = mouseHotkeyClash(
      ref,
      MouseHotkeyKind.pushToTalk,
      Hotkey(modifiers: 0, key: prefs.pushToTalkKey),
    );

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSwitchTile(
            key: const Key('voice_push_to_talk'),
            contentPadding: EdgeInsets.zero,
            value: prefs.pushToTalk,
            title: l10n.pushToTalkOnlyWhileHeld,
            // Where the key is heard is the one thing that differs between
            // systems, and the one thing somebody needs before relying on it
            // inside a game.
            subtitle: OverlayChannel.hasGlobalPushToTalk
                ? l10n.pushToTalkEverywhere
                : kIsWeb
                ? l10n.pushToTalkTabInFront
                : l10n.pushToTalkInAppOnly,
            details: l10n.pushToTalkDetails,
            onChanged: notifier.setPushToTalk,
          ),
          if (prefs.pushToTalk) ...[
            const SettingsDivider(),
            ValueListenableBuilder(
              // Listened to: the platform answers after the rebuild that
              // choosing the key causes.
              valueListenable: binder.failed,
              builder: (context, failed, _) => HotkeyRow(
                key: const Key('voice_push_to_talk_key'),
                label: l10n.pushToTalkKey,
                hotkey: Hotkey(modifiers: 0, key: prefs.pushToTalkKey),
                keyOf: (key) => switch (pushToTalkKeyFor(key)) {
                  final int vk => Hotkey(modifiers: 0, key: vk),
                  null => null,
                },
                buttonOf: (buttons) => switch (pushToTalkButtonFor(buttons)) {
                  final int vk => Hotkey(modifiers: 0, key: vk),
                  null => null,
                },
                labelOf: (hotkey) => pushToTalkKeyLabel(hotkey.key),
                prompt: l10n.pushToTalkPressKey,
                problem: prefs.pushToTalkKey == 0
                    ? l10n.pushToTalkNoKey
                    : failed
                    ? l10n.pushToTalkWatchFailed
                    : clash,
                onChanged: (hotkey) => notifier.setPushToTalkKey(hotkey.key),
              ),
            ),
            const SettingsDivider(),
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 160,
                  child: Text(
                    l10n.pushToTalkReleaseDelay,
                    style: context.text.messageBody,
                  ),
                ),
                Expanded(
                  child: SettingsChoice<int>(
                    key: const Key('voice_push_to_talk_release'),
                    values: kPushToTalkReleaseChoicesMs,
                    selected: prefs.pushToTalkReleaseMs,
                    labelOf: (ms) => '$ms ms',
                    onChanged: notifier.setPushToTalkReleaseMs,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(l10n.pushToTalkReleaseHint, style: context.text.timestamp),
          ],
        ],
      ),
    );
  }
}

/// Says that the running call keeps the bitrate it was joined with, for as
/// long as another one is chosen.
class _NextCallHint extends ConsumerWidget {
  const _NextCallHint({required this.selectedKbps});

  final int selectedKbps;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final call = ref.watch(callControllerProvider);
    return ListenableBuilder(
      listenable: call,
      builder: (context, _) {
        final kbps = call.callMicBitrateKbps;
        if (kbps == null || kbps == selectedKbps) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(
            key: const Key('voice_mic_bitrate_next_call'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 16, color: context.colors.warning),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.callStaysAtBitrate(kbps),
                    style: context.text.subtitle.copyWith(
                      color: context.colors.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
