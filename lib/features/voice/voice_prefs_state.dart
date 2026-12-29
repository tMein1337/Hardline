// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'push_to_talk.dart';

/// How hard noise is taken out of the microphone.
enum NoiseSuppressionLevel {
  /// Not at all.
  off,

  /// WebRTC's own suppressor (or the browser's, or Apple's): takes out
  /// steady noise such as a fan.
  standard,

  /// Hardline's own filter in WebRTC's place, see `noise_filter.dart`: also
  /// takes out keyboards and other sudden noise. Where there is none it is
  /// [standard].
  strong,
}

/// Upper bound for any stored or applied gain.
const double kMaxVolume = 2.0;

/// A remembered audio device.
///
/// Both id and label are stored on purpose. Windows device ids are GUIDs that
/// usually survive reboots, but they change when a device is moved to another
/// USB port or its driver is reinstalled — at which point matching by label
/// still finds the user's headphones instead of silently falling back to
/// whatever LiveKit would have picked.
@immutable
class AudioDeviceRef {
  const AudioDeviceRef({required this.deviceId, required this.label});

  final String deviceId;
  final String label;

  Map<String, Object?> toJson() => {'id': deviceId, 'label': label};

  static AudioDeviceRef? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final label = json['label'];
    if (id is! String || id.isEmpty) return null;
    return AudioDeviceRef(deviceId: id, label: label is String ? label : '');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AudioDeviceRef &&
          deviceId == other.deviceId &&
          label == other.label;

  @override
  int get hashCode => Object.hash(deviceId, label);
}

/// Volumes for one *device* of one person.
///
/// Keyed per device because the same colleague is quiet from their laptop's
/// built-in microphone and loud from their desk mic. A device nobody has set
/// yet starts at what was last chosen for the person, see
/// [VoiceUserPrefs.latest].
@immutable
class VoiceDeviceAudio {
  const VoiceDeviceAudio({this.micVolume = 1.0, this.screenVolume = 1.0});

  /// Linear gain, 1.0 = unchanged. Clamped on parse, see [fromJson].
  final double micVolume;
  final double screenVolume;

  bool get isDefault => micVolume == 1.0 && screenVolume == 1.0;

  VoiceDeviceAudio copyWith({double? micVolume, double? screenVolume}) =>
      VoiceDeviceAudio(
        micVolume: micVolume ?? this.micVolume,
        screenVolume: screenVolume ?? this.screenVolume,
      );

  Map<String, Object?> toJson() => {'mic': micVolume, 'screen': screenVolume};

  /// Clamps at parse time rather than at playback.
  ///
  /// A hand-edited or corrupted `"mic": 50` would otherwise be applied as a
  /// 50x gain the instant a call connects — loud enough to hurt. Clamping here
  /// means no code path downstream can produce that, whatever it does.
  static VoiceDeviceAudio fromJson(Object? json) {
    if (json is! Map) return const VoiceDeviceAudio();
    double read(String key) {
      final value = json[key];
      if (value is num) return value.toDouble().clamp(0.0, kMaxVolume);
      return 1.0;
    }

    return VoiceDeviceAudio(
      micVolume: read('mic'),
      screenVolume: read('screen'),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VoiceDeviceAudio &&
          micVolume == other.micVolume &&
          screenVolume == other.screenVolume;

  @override
  int get hashCode => Object.hash(micVolume, screenVolume);
}

/// What we remember about one person.
///
/// Note the split: [locallyMuted] belongs to the *person* while [devices] holds
/// per-device volumes. Muting someone is a statement about them — it should
/// hold whichever machine they happen to be on — whereas a gain is mostly a
/// property of the microphone at the other end.
@immutable
class VoiceUserPrefs {
  const VoiceUserPrefs({
    this.locallyMuted = false,
    this.latest,
    this.devices = const {},
  });

  final bool locallyMuted;

  /// The volumes last chosen for this person, on whichever device.
  ///
  /// Null when none were chosen since this exists. Settings from before are
  /// written back without it, exactly as they were: settings sync would take
  /// anything else for a change made just now, and undo newer ones. It is not
  /// guessed from [devices] either: those left out a device at 100%, which
  /// would now start at the volume of another.
  final VoiceDeviceAudio? latest;

  /// Matrix device id to the volumes chosen for it. One set back to 100% stays
  /// too: it is a choice against [latest], now or after the next change.
  final Map<String, VoiceDeviceAudio> devices;

  bool get isDefault => !locallyMuted && latest == null && devices.isEmpty;

  /// Volumes for one device.
  ///
  /// A device without its own starts at [latest] rather than at 100%. Signing
  /// in again, or opening the web version in a private window, makes a new
  /// device id for the same person at the same microphone, and somebody turned
  /// down yesterday must not be back at full volume today.
  ///
  /// That goes for every device nobody moved a slider for, also one heard
  /// before: it follows the last choice for the person. Keeping it where it
  /// was would take an entry for each device ever met in a call, and each new
  /// one would be synced as if it were a choice. A boost carries over like a
  /// cut does: a quiet person is no louder for having signed in again.
  VoiceDeviceAudio forDevice(String deviceId) =>
      devices[deviceId] ?? latest ?? const VoiceDeviceAudio();

  /// These settings with [update] applied to the volumes of [deviceId].
  ///
  /// [connected] are the devices the person is in the call with. The others
  /// among them keep the volume they have: only the slider that was moved may
  /// change anything that can be heard now.
  ///
  /// [settled] is false while the slider is still moving. Volumes it only
  /// passes through are not where a device that joins meanwhile should start.
  VoiceUserPrefs withDevice(
    String deviceId,
    VoiceDeviceAudio Function(VoiceDeviceAudio) update, {
    Iterable<String> connected = const [],
    bool settled = true,
  }) {
    return copyWith(
      latest: settled ? update(latest ?? forDevice(deviceId)) : null,
      devices: {
        ...devices,
        for (final other in connected) other: forDevice(other),
        deviceId: update(forDevice(deviceId)),
      },
    );
  }

  VoiceUserPrefs copyWith({
    bool? locallyMuted,
    VoiceDeviceAudio? latest,
    Map<String, VoiceDeviceAudio>? devices,
  }) => VoiceUserPrefs(
    locallyMuted: locallyMuted ?? this.locallyMuted,
    latest: latest ?? this.latest,
    devices: devices ?? this.devices,
  );

  Map<String, Object?> toJson() => {
    if (locallyMuted) 'muted': true,
    if (latest case final latest?) 'latest': latest.toJson(),
    'devices': {
      for (final entry in devices.entries) entry.key: entry.value.toJson(),
    },
  };

  static VoiceUserPrefs fromJson(Object? json) {
    if (json is! Map) return const VoiceUserPrefs();
    final rawDevices = json['devices'];
    // A v1 blob stored `mic`/`screen` directly on the user. The mute flag
    // still means what it did; the volumes are dropped, as they always were.
    final devices = {
      if (rawDevices is Map)
        for (final entry in rawDevices.entries)
          if (entry.key is String)
            entry.key as String: VoiceDeviceAudio.fromJson(entry.value),
    };
    return VoiceUserPrefs(
      locallyMuted: json['muted'] == true,
      latest: json['latest'] is Map
          ? VoiceDeviceAudio.fromJson(json['latest'])
          : null,
      devices: devices,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VoiceUserPrefs &&
          locallyMuted == other.locallyMuted &&
          latest == other.latest &&
          mapEquals(devices, other.devices);

  @override
  int get hashCode => Object.hash(
    locallyMuted,
    latest,
    Object.hashAllUnordered(
      devices.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

/// The quietest threshold the slider offers, in dB.
///
/// The tap's own floor, and not a round number chosen for looks. A floor above
/// somebody's voice is a threshold they cannot reach, and a gate that never
/// opens — so the slider goes all the way down to what silence reads, even
/// though since the reading became the loudest of many narrow bands (see
/// `MicTap.bandCount`) a voice lands far above it.
const kMinThresholdDb = -100.0;

/// The loudest threshold the slider offers, in dB.
///
/// Not a design choice: the visualizer the tap reads clamps its own input here,
/// so nothing above -30 dB can be told from -30 dB.
const kMaxThresholdDb = -30.0;

/// Where the threshold starts, in dB.
///
/// Low, deliberately. Until somebody has watched the meter this only decides
/// when their own avatar rings, and a ring that is too eager is a far smaller
/// annoyance than one that never appears — which is the complaint that started
/// this whole feature.
///
/// **-80, and it was -95** on the old one-band reading, where talking measured
/// around -90. On the current scale a word played at -14 dBFS reads about -42
/// and a murmur at -52 dBFS about -80 (`integration_test/call_flow.dart`), so
/// this sits at a murmur: any speech clears it, an ordinary quiet room does
/// not. -95 now would be under the noise of most rooms, and ring forever.
const kDefaultThresholdDb = -80.0;

/// Which scale [VoicePrefsState.micThresholdDb] and
/// [VoicePrefsState.micGainDb] were set on.
///
/// 2 since `MicTap` reads the loudest of many bands rather than one wide one,
/// which moved every reading up by tens of decibels. A threshold or trim set
/// against the old meter means nothing on the new one — a +40 trim would pin
/// the meter to the ceiling and hold the gate and the ring open for good — so
/// values stored without this marker are dropped for the defaults rather than
/// misapplied.
///
/// 3 since the microphone is recorded at 48 kHz on Windows with echo
/// cancellation on; see [kWindowsRateShiftDb].
const kMeterScale = 3;

/// How much louder the same room noise reads on Windows since scale 3, in dB.
///
/// The meter always analyses the same number of samples, so at 48 instead of
/// 16 kHz each frequency step is three times as wide and holds three times the
/// noise: 10 * log10(3). A threshold set before moves up with it, or the gate
/// would stand open on noise it used to stop.
const kWindowsRateShiftDb = 5.0;

/// How much the microphone reading can be trimmed up, in dB.
///
/// Not a gain on the audio — nothing here changes how loud anybody sounds; see
/// `audio_level_sampler.dart`. It moves the *measurement* so a quiet microphone
/// lands somewhere the threshold slider has room to work, instead of pinned
/// against the bottom of the scale where a decibel of travel is most of the
/// useful range.
const kMaxMicGainDb = 60.0;

/// The microphone bitrates offered, in kbit/s.
///
/// A fixed list rather than a slider: Opus does not get audibly better in
/// small steps, and five stops cover everything from "a weak connection" to
/// "as good as voice gets". 32 is where Opus speech in mono stops sounding
/// thin; past 128 a single voice gains nothing a listener could pick out.
const kMicBitrateChoicesKbps = [32, 48, 64, 96, 128];

/// The microphone bitrate a fresh install sends, in kbit/s.
///
/// The highest offered. livekit_client's own default is 48
/// (`AudioEncoding.presetMusic`), but a voice call is a handful of tracks:
/// even ten people at 128 kbit/s each is about 1.3 Mbit/s down and 128 kbit/s
/// up, which no connection that can carry a call at all will notice. Lower
/// stops are there for one that cannot.
const kDefaultMicBitrateKbps = 128;

/// Everything the voice feature remembers between runs.
///
/// Mirrors `AppThemeState` in shape deliberately: immutable, JSON round-trip,
/// and a `fromJson` that degrades to defaults rather than throwing, so a
/// corrupt preference can never stop the app from starting.
@immutable
class VoicePrefsState {
  const VoicePrefsState({
    this.selfMuted = false,
    this.deafened = false,
    this.shareSystemAudio = false,
    this.shareAllProgramsAudio = false,
    this.askAudioWhenSharing = true,
    this.verboseCallLog = false,
    this.micThresholdDb = kDefaultThresholdDb,
    this.micGainDb = 0,
    this.noiseGate = false,
    this.pushToTalk = false,
    this.pushToTalkKey = 0,
    this.pushToTalkReleaseMs = kDefaultPushToTalkReleaseMs,
    this.micBitrateKbps = kDefaultMicBitrateKbps,
    this.echoCancellation = true,
    this.noiseSuppression = true,
    this.strongNoiseSuppression = false,
    this.autoGainControl = true,
    this.highPassFilter = true,
    this.doubleClickToJoin = false,
    this.callSounds = true,
    this.participantSounds = true,
    this.controlSounds = true,
    this.appVolume = 1.0,
    this.inputDevice,
    this.outputDevice,
    this.users = const {},
  });

  const VoicePrefsState.empty() : this();

  final bool selfMuted;
  final bool deafened;

  /// Whether a screen share also carries the shared application's audio.
  ///
  /// Off by default, and deliberately a setting rather than a prompt on every
  /// share. Capturing system audio while listening on speakers can feed the
  /// other participants' voices back to them, and that is a nasty surprise to
  /// spring on someone mid-call — better a choice made once, deliberately.
  final bool shareSystemAudio;

  /// Whether a screen share on Linux Wayland carries the sound of every
  /// program but Hardline.
  ///
  /// Its own setting rather than [shareSystemAudio]: on Wayland the desktop
  /// does not say what was picked, so there is no one program to take the
  /// sound of, and everything goes out, other calls and notifications too.
  /// Someone who chose the narrower sharing, or restored settings from
  /// Windows, has not agreed to that. Off by default, like the other.
  final bool shareAllProgramsAudio;

  /// In a browser: whether sharing asks the browser for sound as well. The
  /// browser's own dialog then offers it where it can (a tab's sound in
  /// Chrome and Edge, the screen's on Windows), and the person decides
  /// there, so this is on by default unlike the two above.
  final bool askAudioWhenSharing;

  /// Pipe livekit_client's own log to the console.
  ///
  /// Off, because it is several lines per second during a call. On, because a
  /// call that will not connect is close to undiagnosable without it: the
  /// exception says the media never came up, and only the log says which
  /// candidates were offered and whether any pair ever connected. See
  /// `call_logging.dart`.
  final bool verboseCallLog;

  /// The microphone level, in dB, at which you count as speaking.
  ///
  /// Always in force: it is what lights your own avatar's ring, whether or not
  /// [noiseGate] is on. LiveKit's own answer to "is this person speaking" is
  /// decided by the SFU with a threshold no client can reach, and it is set
  /// high enough that ordinary speech does not reliably trip it — which is the
  /// whole reason this exists.
  ///
  /// Decibels rather than an abstract fraction so the number on the slider is
  /// the number on the meter, and so it means the same thing tomorrow.
  final double micThresholdDb;

  /// Decibels added to the microphone reading before anything looks at it.
  ///
  /// A trim on the *measurement*, not on the audio. It exists for a quiet
  /// microphone, which would otherwise spend the whole scale in its bottom few
  /// decibels. It was once needed by everybody, when the reading was a single
  /// wide band and systematically low; see `MicTap.bandCount`.
  final double micGainDb;

  /// Whether [micThreshold] also stops audio being sent.
  ///
  /// Off by default, and that is not timidity: a threshold that suits one
  /// microphone will cut somebody else off mid-sentence, and being inaudible
  /// is a failure you cannot notice yourself. Turning it on is a decision made
  /// while watching the meter, which is where the setting lives.
  final bool noiseGate;

  /// Whether the microphone only sends while [pushToTalkKey] is held.
  ///
  /// Off by default: somebody who joins a call expects to be heard. While on
  /// and a key is chosen it replaces [noiseGate] — the two would otherwise
  /// fight over one microphone, and the gate's reading is of a track push to
  /// talk keeps silent.
  final bool pushToTalk;

  /// The key push to talk listens for, as a Win32 virtual-key code; zero for
  /// none. See `pushToTalkKeyFor`.
  final int pushToTalkKey;

  /// How long the microphone stays open after the key comes up. One of
  /// [kPushToTalkReleaseChoicesMs].
  final int pushToTalkReleaseMs;

  /// Whether push to talk is in force: switched on and given a key.
  ///
  /// Switched on with no key is not in force. Taking that literally would be a
  /// microphone that can never open, chosen by nobody.
  bool get pushToTalkActive => pushToTalk && pushToTalkKey != 0;

  /// The most the microphone may send, in kbit/s. One of
  /// [kMicBitrateChoicesKbps].
  ///
  /// The ceiling WebRTC hands the Opus encoder, and without send-side
  /// bandwidth estimation for audio it is also what Opus aims for. Read when a
  /// call is joined, so a change applies from the next call.
  final int micBitrateKbps;

  /// WebRTC's echo cancellation on the microphone.
  ///
  /// The four processing switches below are on by default, and that is the
  /// right default for a laptop with speakers. They are switches because they
  /// are not free: noise suppression makes a voice slightly muffled or
  /// metallic, automatic gain "pumps" the level between words, and with a good
  /// microphone and headphones none of them has anything to fix. Echo
  /// cancellation is the one to leave on whenever the call comes out of
  /// speakers — without it the others hear themselves.
  ///
  /// Applied to a running call by restarting the microphone in place (see
  /// `LiveKitCallController.applyMicProcessing`), not only from the next one.
  final bool echoCancellation;

  /// Noise suppression on the microphone. See [echoCancellation], and
  /// [noiseSuppressionLevel] for what it is done with.
  final bool noiseSuppression;

  /// Whether noise suppression, while on, is the strong one. Kept apart from
  /// [noiseSuppression] so that a platform without the strong filter, and a
  /// version from before it, read the same settings as on or off.
  final bool strongNoiseSuppression;

  /// The two above as the one choice the settings offer.
  NoiseSuppressionLevel get noiseSuppressionLevel => !noiseSuppression
      ? NoiseSuppressionLevel.off
      : strongNoiseSuppression
      ? NoiseSuppressionLevel.strong
      : NoiseSuppressionLevel.standard;

  /// WebRTC's automatic gain control on the microphone. See [echoCancellation].
  final bool autoGainControl;

  /// WebRTC's high-pass filter on the microphone: removes rumble below the
  /// voice (desk knocks, footsteps, mains hum). On by default, as in browsers;
  /// livekit_client's own default is off. See [echoCancellation].
  final bool highPassFilter;

  /// Whether double-clicking a channel joins the call running in it.
  ///
  /// Off by default: joining opens the microphone, which a stray second
  /// click should not do to somebody who never asked for this.
  final bool doubleClickToJoin;

  /// Whether a short cue plays when you join or leave a call.
  ///
  /// On by default: without one, the only sign that a join went through is a
  /// change in a sidebar you may not be looking at — and a call that dropped
  /// you is silent in exactly the way a quiet call is.
  final bool callSounds;

  /// Whether a softer cue plays when somebody else joins or leaves your call.
  ///
  /// Separate from [callSounds] because it is the one that can get busy: a
  /// large channel with people coming and going would chime all evening. Never
  /// played while deafened, whatever this says.
  final bool participantSounds;

  /// Whether a cue plays when you mute or unmute, deafen or undeafen, or
  /// start or stop sharing a screen.
  ///
  /// Mostly for the hotkeys: pressed from inside a game, they change state in
  /// a window you cannot see, and the cue is the only confirmation you get.
  final bool controlSounds;

  /// How loud Hardline plays everything: voices, shared screens, call cues
  /// and the ringing of a direct call. Linear gain, 1.0 = unchanged.
  ///
  /// Multiplies the per-person volumes rather than replacing them, so turning
  /// the whole app down keeps the balance somebody set between people.
  final double appVolume;

  /// Null means "whatever the platform picks".
  ///
  /// Worth setting explicitly: livekit_client does not follow the OS default,
  /// it takes the first enumerated device, which is regularly a virtual cable.
  final AudioDeviceRef? inputDevice;
  final AudioDeviceRef? outputDevice;

  /// Matrix user id to what we remember about them.
  ///
  /// Sparse — only users who differ from the defaults are stored, the same way
  /// `AppThemeState.overrides` is sparse. Otherwise this grows one entry per
  /// person ever met in a call and never shrinks.
  final Map<String, VoiceUserPrefs> users;

  /// Never null, so callers do not have to null-check every lookup.
  VoiceUserPrefs forUser(String userId) =>
      users[userId] ?? const VoiceUserPrefs();

  /// Convenience for the common lookup: this person, on this device.
  VoiceDeviceAudio audioFor(String userId, String deviceId) =>
      forUser(userId).forDevice(deviceId);

  /// What a sound with a volume of its own plays at, with [appVolume] on top.
  ///
  /// Clamped again: two boosts in a row would otherwise reach four times the
  /// level, which is distortion rather than loudness.
  ///
  /// [max] is the most this platform plays, 1 in a browser. [volume] is held
  /// to it first: a person at 200%, synced from a desktop, already plays at
  /// 100% there, and has to get quieter with everybody else.
  double playbackVolume(double volume, {double max = kMaxVolume}) =>
      (volume.clamp(0.0, max) * appVolume).clamp(0.0, max);

  VoicePrefsState copyWith({
    bool? selfMuted,
    bool? deafened,
    bool? shareSystemAudio,
    bool? shareAllProgramsAudio,
    bool? askAudioWhenSharing,
    bool? verboseCallLog,
    double? micThresholdDb,
    double? micGainDb,
    bool? noiseGate,
    bool? pushToTalk,
    int? pushToTalkKey,
    int? pushToTalkReleaseMs,
    int? micBitrateKbps,
    bool? echoCancellation,
    bool? noiseSuppression,
    bool? strongNoiseSuppression,
    bool? autoGainControl,
    bool? highPassFilter,
    bool? doubleClickToJoin,
    bool? callSounds,
    bool? participantSounds,
    bool? controlSounds,
    double? appVolume,
    AudioDeviceRef? inputDevice,
    AudioDeviceRef? outputDevice,
    Map<String, VoiceUserPrefs>? users,
  }) => VoicePrefsState(
    selfMuted: selfMuted ?? this.selfMuted,
    deafened: deafened ?? this.deafened,
    shareSystemAudio: shareSystemAudio ?? this.shareSystemAudio,
    shareAllProgramsAudio: shareAllProgramsAudio ?? this.shareAllProgramsAudio,
    askAudioWhenSharing: askAudioWhenSharing ?? this.askAudioWhenSharing,
    verboseCallLog: verboseCallLog ?? this.verboseCallLog,
    micThresholdDb: micThresholdDb ?? this.micThresholdDb,
    micGainDb: micGainDb ?? this.micGainDb,
    noiseGate: noiseGate ?? this.noiseGate,
    pushToTalk: pushToTalk ?? this.pushToTalk,
    pushToTalkKey: pushToTalkKey ?? this.pushToTalkKey,
    pushToTalkReleaseMs: pushToTalkReleaseMs ?? this.pushToTalkReleaseMs,
    micBitrateKbps: micBitrateKbps ?? this.micBitrateKbps,
    echoCancellation: echoCancellation ?? this.echoCancellation,
    noiseSuppression: noiseSuppression ?? this.noiseSuppression,
    strongNoiseSuppression:
        strongNoiseSuppression ?? this.strongNoiseSuppression,
    autoGainControl: autoGainControl ?? this.autoGainControl,
    highPassFilter: highPassFilter ?? this.highPassFilter,
    doubleClickToJoin: doubleClickToJoin ?? this.doubleClickToJoin,
    callSounds: callSounds ?? this.callSounds,
    participantSounds: participantSounds ?? this.participantSounds,
    controlSounds: controlSounds ?? this.controlSounds,
    appVolume: appVolume ?? this.appVolume,
    inputDevice: inputDevice ?? this.inputDevice,
    outputDevice: outputDevice ?? this.outputDevice,
    users: users ?? this.users,
  );

  Map<String, Object?> toJson() => {
    'version': 2,
    'selfMuted': selfMuted,
    'deafened': deafened,
    'shareSystemAudio': shareSystemAudio,
    'shareAllProgramsAudio': shareAllProgramsAudio,
    'askAudioWhenSharing': askAudioWhenSharing,
    'verboseCallLog': verboseCallLog,
    'meterScale': kMeterScale,
    'micThresholdDb': micThresholdDb,
    'micGainDb': micGainDb,
    'noiseGate': noiseGate,
    'pushToTalk': pushToTalk,
    'pushToTalkKey': pushToTalkKey,
    'pushToTalkReleaseMs': pushToTalkReleaseMs,
    'micBitrateKbps': micBitrateKbps,
    'echoCancellation': echoCancellation,
    'noiseSuppression': noiseSuppression,
    'strongNoiseSuppression': strongNoiseSuppression,
    'autoGainControl': autoGainControl,
    'highPassFilter': highPassFilter,
    'doubleClickToJoin': doubleClickToJoin,
    'callSounds': callSounds,
    'participantSounds': participantSounds,
    'controlSounds': controlSounds,
    'appVolume': appVolume,
    if (inputDevice != null) 'inputDevice': inputDevice!.toJson(),
    if (outputDevice != null) 'outputDevice': outputDevice!.toJson(),
    'users': {
      for (final entry in users.entries)
        if (!entry.value.isDefault) entry.key: entry.value.toJson(),
    },
  };

  /// Tolerant of anything: an unknown `version`, wrong types, missing keys.
  static VoicePrefsState fromJson(Map<String, Object?> json) {
    final rawUsers = json['users'];
    // Set against another meter, they would be misread on this one.
    final scale = json['meterScale'];
    final sameScale = scale == kMeterScale || scale == 2;
    final shiftDb =
        scale == 2 &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.windows &&
            json['echoCancellation'] != false
        ? kWindowsRateShiftDb
        : 0.0;
    return VoicePrefsState(
      selfMuted: json['selfMuted'] == true,
      deafened: json['deafened'] == true,
      shareSystemAudio: json['shareSystemAudio'] == true,
      shareAllProgramsAudio: json['shareAllProgramsAudio'] == true,
      askAudioWhenSharing: json['askAudioWhenSharing'] != false,
      verboseCallLog: json['verboseCallLog'] == true,
      // A stored threshold outside the slider's range would be a gate nobody
      // could reopen from the settings screen.
      micThresholdDb: switch (json['micThresholdDb']) {
        final num value when sameScale => (value + shiftDb).toDouble().clamp(
          kMinThresholdDb,
          kMaxThresholdDb,
        ),
        _ => kDefaultThresholdDb,
      },
      micGainDb: switch (json['micGainDb']) {
        final num value when sameScale => value.toDouble().clamp(
          0.0,
          kMaxMicGainDb,
        ),
        _ => 0.0,
      },
      noiseGate: json['noiseGate'] == true,
      pushToTalk: json['pushToTalk'] == true,
      pushToTalkKey: switch (json['pushToTalkKey']) {
        final int key when key > 0 && key < 0x100 => key,
        _ => 0,
      },
      pushToTalkReleaseMs: switch (json['pushToTalkReleaseMs']) {
        final int ms when kPushToTalkReleaseChoicesMs.contains(ms) => ms,
        _ => kDefaultPushToTalkReleaseMs,
      },
      // Only a value the settings offer: anything else could not be shown as
      // selected, and a hand-edited 5 or 500 would not be a choice anybody
      // made.
      micBitrateKbps: switch (json['micBitrateKbps']) {
        final int value when kMicBitrateChoicesKbps.contains(value) => value,
        _ => kDefaultMicBitrateKbps,
      },
      // On unless explicitly switched off, including for settings saved
      // before these existed.
      echoCancellation: json['echoCancellation'] != false,
      noiseSuppression: json['noiseSuppression'] != false,
      strongNoiseSuppression: json['strongNoiseSuppression'] == true,
      autoGainControl: json['autoGainControl'] != false,
      highPassFilter: json['highPassFilter'] != false,
      doubleClickToJoin: json['doubleClickToJoin'] == true,
      // `!= false`, not `== true`: on by default, including for settings saved
      // before these existed.
      callSounds: json['callSounds'] != false,
      participantSounds: json['participantSounds'] != false,
      controlSounds: json['controlSounds'] != false,
      // Clamped here for the reason given at [VoiceDeviceAudio.fromJson].
      appVolume: switch (json['appVolume']) {
        final num value => value.toDouble().clamp(0.0, kMaxVolume),
        _ => 1.0,
      },
      inputDevice: AudioDeviceRef.fromJson(json['inputDevice']),
      outputDevice: AudioDeviceRef.fromJson(json['outputDevice']),
      users: rawUsers is Map
          ? {
              for (final entry in rawUsers.entries)
                if (entry.key is String)
                  entry.key as String: VoiceUserPrefs.fromJson(entry.value),
            }
          : const {},
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VoicePrefsState &&
          selfMuted == other.selfMuted &&
          deafened == other.deafened &&
          shareSystemAudio == other.shareSystemAudio &&
          shareAllProgramsAudio == other.shareAllProgramsAudio &&
          askAudioWhenSharing == other.askAudioWhenSharing &&
          verboseCallLog == other.verboseCallLog &&
          micThresholdDb == other.micThresholdDb &&
          micGainDb == other.micGainDb &&
          noiseGate == other.noiseGate &&
          pushToTalk == other.pushToTalk &&
          pushToTalkKey == other.pushToTalkKey &&
          pushToTalkReleaseMs == other.pushToTalkReleaseMs &&
          micBitrateKbps == other.micBitrateKbps &&
          echoCancellation == other.echoCancellation &&
          noiseSuppression == other.noiseSuppression &&
          strongNoiseSuppression == other.strongNoiseSuppression &&
          autoGainControl == other.autoGainControl &&
          highPassFilter == other.highPassFilter &&
          doubleClickToJoin == other.doubleClickToJoin &&
          callSounds == other.callSounds &&
          participantSounds == other.participantSounds &&
          controlSounds == other.controlSounds &&
          appVolume == other.appVolume &&
          inputDevice == other.inputDevice &&
          outputDevice == other.outputDevice &&
          mapEquals(users, other.users);

  @override
  int get hashCode => Object.hashAll([
    selfMuted,
    deafened,
    shareSystemAudio,
    shareAllProgramsAudio,
    askAudioWhenSharing,
    verboseCallLog,
    micThresholdDb,
    micGainDb,
    noiseGate,
    pushToTalk,
    pushToTalkKey,
    pushToTalkReleaseMs,
    micBitrateKbps,
    echoCancellation,
    noiseSuppression,
    strongNoiseSuppression,
    autoGainControl,
    highPassFilter,
    doubleClickToJoin,
    callSounds,
    participantSounds,
    controlSounds,
    appVolume,
    inputDevice,
    outputDevice,
    Object.hashAllUnordered(
      users.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  ]);
}
