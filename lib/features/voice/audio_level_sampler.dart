// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart' as lk;

import 'capture_keeper.dart';
import 'gate_encodings.dart';
import 'mic_tap.dart';
import 'noise_gate.dart';

/// The gate's user-facing settings, read fresh on every tick.
@immutable
class GateSettings {
  const GateSettings({
    required this.enabled,
    required this.thresholdDb,
    required this.gainDb,
    this.pushToTalk = false,
    this.talking = false,
  });

  final bool enabled;

  /// Whether push to talk decides instead of the level.
  ///
  /// The caller switches [enabled] off whenever this is on: a level gate
  /// reading a track that push to talk holds silent would only ever close.
  final bool pushToTalk;

  /// Whether the push-to-talk key is held, tail included. Meaningless unless
  /// [pushToTalk].
  final bool talking;

  /// On [MicTap]'s scale, so the number here is the number on the slider.
  final double thresholdDb;

  /// Added to the reading **before** the threshold is applied.
  ///
  /// Which is the only order that makes sense: the trim exists to move a quiet
  /// microphone into the part of the scale the threshold can work in, so a
  /// threshold compared against the untrimmed reading would be comparing
  /// against the very number the trim was there to fix.
  ///
  /// It does not touch the audio. See [AudioLevelSampler].
  final double gainDb;
}

/// Measures who is making sound, and gates the microphone.
///
/// Everything here exists because **LiveKit will not tell us either of these
/// things at a useful resolution.** The SFU decides who is "speaking" with a
/// threshold of its own that no client can reach, and reports it a couple of
/// times a second; that is what made the speaking ring only light up for
/// somebody talking loudly. Levels measured on this machine are the only
/// numbers we control.
///
/// The two halves are measured differently, and for different reasons:
///
///  * **Locally**, through [MicTap] — a sink on the capture track, upstream of
///    the gate. It has to be upstream: the gate works by disabling that track,
///    and anything reading it downstream would be measuring the gate's own
///    handiwork, see silence, and never reopen.
///  * **Remotely**, `inbound-rtp.totalAudioEnergy` over `totalSamplesDuration`
///    from the statistics. Both accumulate, so the RMS across a tick is the
///    square root of one delta divided by the other. Cumulative counters are
///    used rather than an instantaneous reading because they cannot miss a
///    burst *between* two polls — everything that arrived is in the total.
///
/// `media-source.audioLevel` would be the obvious local reading and is not the
/// first choice, for exactly the reason above: it is measured on the track the
/// gate mutes. It is kept as a fallback for builds where the tap never starts.
///
/// ## The trim is on the measurement, not on the audio
///
/// [GateSettings.gainDb] is added to the reading before the threshold sees it,
/// and changes nothing about how loud anybody sounds. It cannot: WebRTC exposes
/// no gain on a local capture source (`SetVolume` is playout gain, implemented
/// for remote sources only), and automatic gain control is already running.
///
/// It is for a microphone that reads quietly — a quiet room, a soft speaker,
/// an interface with little gain — so that its voice lands where the threshold
/// has room to work. It used to be needed by everybody: the tap once read one
/// wide band, which put ordinary talking near -90 on this scale. It now reads
/// the loudest of many narrow ones (see `MicTap.bandCount`), and a voice sits
/// tens of decibels higher without help.
///
/// If somebody is too quiet for *other people*, this is not the control for it
/// — that is the microphone's own level, in the operating system's sound
/// settings.
class AudioLevelSampler {
  AudioLevelSampler({
    required this.readGateSettings,
    required this.onMicLevel,
    required this.onAudible,
    this.playoutGain,
  });

  /// Read on every tick, so moving the slider takes effect immediately rather
  /// than at the start of the next call.
  final GateSettings Function() readGateSettings;

  /// The gain a remote track is played with, by identity and source.
  ///
  /// WebRTC counts `totalAudioEnergy` after applying it, so it is divided out
  /// again: turning the app down must not put out everybody's rings. At zero
  /// there is nothing left to measure, and no ring, as while deafened.
  final double Function(String identity, lk.TrackSource source)? playoutGain;

  final ValueChanged<MicLevel> onMicLevel;

  /// The LiveKit identities that are currently making a sound we can hear.
  final ValueChanged<Set<String>> onAudible;

  /// How often the microphone is measured.
  ///
  /// The gate's responsiveness is bounded by this: a word cannot open the gate
  /// before the next tick, and the start of it is not sent until then. It was
  /// 100ms, which could swallow most of a first syllable.
  ///
  /// **10ms costs next to nothing**, because the tick does not measure
  /// anything. The measuring — a 2048-point FFT on every 10ms audio frame, and
  /// the event that carries it to Dart — is done by [MicTap] a hundred times a
  /// second however often this looks. A tick only takes the loudest reading
  /// that arrived since the last one and compares it with the breakpoint; the
  /// sender is touched only when the gate actually changes state. What does
  /// grow is the rate the meter is redrawn at, and only while somebody has it
  /// on screen. Faster than 10ms would only read the same frame twice.
  static const _micInterval = Duration(milliseconds: 10);

  /// How often remote levels are read.
  ///
  /// Much slower than the microphone, on purpose. Remote levels only move a
  /// ring, and unlike the microphone each one is a statistics call
  /// across the platform channel, paid *per participant* — so this is the
  /// half worth economising on, and the half that would actually cost
  /// something at a hundred ticks a second.
  static const _remoteInterval = Duration(milliseconds: 200);

  /// The level below which a received signal is treated as nothing.
  ///
  /// Deliberately almost zero. The requirement is that a ring appears for any
  /// audio at all, however quiet, so this is set only high enough to ignore
  /// the numerical dust that decoders emit during silence — about -80 dBFS,
  /// far below anything a person could hear.
  static const _audibleFloor = 1e-4;

  lk.Room? _room;
  Timer? _timer;

  /// Bumped by [stop]. A tick started before it compares this after each of
  /// its awaits, and gives up rather than attach the tap or start the
  /// [CaptureKeeper] again on a call `stop` has already put away — with
  /// nothing left that would ever release them.
  int _run = 0;

  /// When remote levels were last read.
  DateTime? _lastRemoteAt;

  /// When the statistics fallback was last asked. See [_statsInterval].
  DateTime? _lastStatsAt;
  bool _sampling = false;
  bool _samplingRemotes = false;

  /// How often the statistics fallback is asked, when the tap is not live.
  ///
  /// Unlike a tick on the tap, it is a real measurement and a platform-channel
  /// round trip, so it keeps the old rate. It never drives the gate anyway —
  /// only the meter and the ring.
  static const _statsInterval = Duration(milliseconds: 100);

  /// Decides whether the microphone is transmitting. Rebuilt whenever the
  /// breakpoint changes; null while the gate is switched off.
  NoiseGate? _liveGate;

  /// Decides whether the avatar rings, and runs whether the gate is on or not.
  ///
  /// A second state machine rather than a reading of the first, because they
  /// answer different questions. With the gate off, "is anything being
  /// withheld" is permanently no — wire a ring to that and it lights on the
  /// first sample of a call and stays lit for the rest of it. "Is this person
  /// over their breakpoint" has an answer either way.
  NoiseGate? _indicator;

  /// Last cumulative reading per remote track, for the delta.
  final Map<String, ({num energy, num duration})> _lastRemote = {};

  /// Whether the gate currently has the microphone shut.
  bool _muzzled = false;

  /// The sender [_muzzled] describes.
  ///
  /// Without this, the open/shut state is held against the sampler while the
  /// thing it describes is replaced underneath it — a device change, an ICE
  /// restart or a republish all hand out a fresh sender, which starts active.
  /// The early return in [_setMicrophoneOpen] would then decide there was
  /// nothing to do and leave the new sender open with the gate believing it
  /// shut.
  String? _muzzledSenderId;

  /// Whether the last attempt to shut the microphone was accepted.
  ///
  /// False once `setParameters` has reported failure. That answer is
  /// load-bearing: it is the difference between "the gate is holding your
  /// microphone shut" and "the gate asked and was ignored", and only one of
  /// those should be drawn as silence on the meter.
  bool _gateEffective = true;

  /// The track push to talk has switched off, so it can be switched back on.
  ///
  /// Kept as the track rather than a flag: a device change or a restart hands
  /// out a fresh track, which starts enabled, and the old one is the one that
  /// still needs putting back if anything does.
  rtc.MediaStreamTrack? _talkShut;

  /// Reads the microphone upstream of the gate. See [MicTap].
  final _tap = MicTap();

  /// Keeps the microphone recording while the gate holds the sender shut,
  /// without which the tap goes dark the moment the gate closes. See
  /// [CaptureKeeper].
  final _keeper = CaptureKeeper();

  /// Begins measuring [room].
  ///
  /// **`stop()` must be awaited before the new room is set.** It is async — it
  /// detaches the tap and reopens the microphone — and its tail sets `_room` to
  /// null. Called without awaiting, that tail lands *after* this method has
  /// installed the new room and started the timer, and quietly wipes it: every
  /// tick then finds no track, reports nothing, and the meter sits on "join a
  /// call" for the whole call. Which is exactly what it did.
  Future<void> start(lk.Room room) async {
    final quieted = _quieted;
    await stop();
    _room = room;
    // Unless the call was hung up meanwhile.
    _ending = quieted != _quieted;
    _quiet = _ending;
    _timer = Timer.periodic(_micInterval, (_) => unawaited(_sample()));
  }

  bool _quiet = false;

  /// Whether [quiet] was called for the current call.
  bool _ending = false;

  /// How often [quiet] was called.
  int _quieted = 0;

  /// Ends the reporting at once, and until the next [start].
  ///
  /// For a call that is ending: nobody is shown as speaking in it any more, and
  /// the microphone stays switched off.
  void quiet() {
    _ending = true;
    _quiet = true;
    _quieted++;
  }

  void _reportMic(MicLevel level) {
    if (!_quiet) onMicLevel(level);
  }

  void _reportAudible(Set<String> audible) {
    if (!_quiet) onAudible(audible);
  }

  Future<void> stop() async {
    _quiet = true;
    _run++;
    _timer?.cancel();
    _timer = null;
    _lastRemoteAt = null;
    _lastStatsAt = null;
    _lastRemote.clear();
    _liveGate?.reset();
    _liveGate = null;
    _indicator = null;
    await _tap.detach();

    // Never leave a call with the microphone shut by a gate that has stopped
    // running. The track outlives this object's interest in it.
    await _openMicrophone();
    await _keeper.release();
    _openTalk();

    _room = null;
    onMicLevel(const MicLevel.none());
    onAudible(const {});
  }

  Future<void> dispose() => stop();

  Future<void> _sample() async {
    // A tick that overruns must not stack on the next one: statistics calls
    // cross a platform channel and can be slower than the interval under load.
    if (_sampling) return;
    _sampling = true;
    try {
      final now = DateTime.now();
      final lastRemote = _lastRemoteAt;
      if (!_samplingRemotes &&
          (lastRemote == null ||
              now.difference(lastRemote) >= _remoteInterval)) {
        _lastRemoteAt = now;
        // Not awaited: one statistics call per participant can take longer
        // than a microphone tick, and the gate must not wait for it to open.
        unawaited(_sampleRemotesGuarded());
      }
      await _sampleMicrophone(_run);
    } catch (error, stack) {
      debugPrint('[voice] audio level sampling failed: $error\n$stack');
    } finally {
      _sampling = false;
    }
  }

  Future<void> _sampleMicrophone(int run) async {
    final track = _localTrack();
    final settings = readGateSettings();
    final now = DateTime.now();

    if (track == null) {
      _liveGate = null;
      _indicator = null;
      _muzzled = false;
      _muzzledSenderId = null;
      _gateEffective = true;
      _reportMic(const MicLevel.none());
      return;
    }

    // A track the user has muted is not a track the gate has anything to say
    // about, and reading a level off it would only produce a meter twitching
    // at zero.
    if (track.muted) {
      _reportMic(const MicLevel.none());
      return;
    }

    _applyTalk(track, settings);

    await _tap.attach(track);
    if (run != _run) {
      // Attached after `stop` detached it. Nothing else would take it down.
      await _tap.detach();
      return;
    }

    // The tap is preferred, but it is native code we do not control and it can
    // simply not be there. Statistics are the fallback, and they are a perfectly
    // good reading *while the gate is open* — which, since the gate ships off,
    // is the case for anybody who has not turned it on. Falling back is what
    // keeps the meter alive on a build where the tap never starts, instead of
    // showing an empty bar with no explanation.
    final tapped = _tap.isLive;
    if (!tapped) {
      final last = _lastStatsAt;
      if (last != null && now.difference(last) < _statsInterval) return;
      _lastStatsAt = now;
    }
    final raw = tapped ? _tap.takePeakDb() : await _statsDb(track);
    if (run != _run) return;

    if (raw == null) {
      _reportMic(const MicLevel.none());
      return;
    }

    // Trim first, threshold second. Everything downstream — the gate, the
    // meter, the speaking ring — works on the trimmed value, so the number a
    // person reads off the meter is the number they set the threshold to.
    //
    // **Silence is not trimmed.** There is nothing to amplify in nothing, and
    // keeping the floor at the floor is what makes the meter honest: a bar
    // sitting at the very bottom says "no signal at all", which is the reading
    // somebody needs in order to tell a dead microphone from a quiet room.
    // Lifting it by the trim would put a +40 dB floor at -60 and make the two
    // indistinguishable.
    final db = raw <= MicTap.silenceDb
        ? MicTap.silenceDb
        : (raw + settings.gainDb).clamp(MicTap.silenceDb, MicTap.ceilingDb);

    // The gate is only allowed to run on the tap. Driving it from statistics
    // would mean measuring the very track it disables: it would read silence,
    // conclude the room was quiet, and never reopen — leaving somebody
    // inaudible with nothing on screen to say so. That is why the gate refuses
    // to switch on without the tap rather than falling back.
    // Answered on every tick, gate or no gate: it is what lights the avatar,
    // and the avatar is not a report on whether audio is being withheld.
    final speaking = _indicatorFor(settings.thresholdDb).update(db, now);

    if (settings.pushToTalk) {
      // The level gate stands down, and lets go of the sender if it held it:
      // push to talk works on the track, one step upstream of the encoding.
      _liveGate = null;
      _gateEffective = true;
      await _openMicrophone();
      await _keeper.release();
      _reportMic(
        MicLevel(
          db: db,
          speaking: speaking && settings.talking,
          gateOpen: settings.talking,
          gateActive: true,
          pushToTalk: true,
        ),
      );
      return;
    }

    if (!settings.enabled || !tapped) {
      _liveGate = null;
      _gateEffective = true;
      await _openMicrophone();
      // The sender is active again and keeps the device recording itself.
      await _keeper.release();
      _reportMic(
        MicLevel(
          db: db,
          speaking: speaking,
          // Nothing is being withheld, so everything is going out.
          gateOpen: true,
          gateActive: false,
          gateAvailable: tapped,
        ),
      );
      return;
    }

    // Rebuilt when the breakpoint moves, because it is final on the gate — a
    // running state machine whose breakpoint changed underneath it would be
    // reasoning about two different questions at once.
    final gate = _liveGate?.thresholdDb == settings.thresholdDb
        ? _liveGate!
        : (_liveGate = NoiseGate(thresholdDb: settings.thresholdDb));

    final open = gate.update(db, now);
    await _setMicrophoneOpen(open, run: run);

    _reportMic(
      MicLevel(
        db: db,
        speaking: speaking,
        // What is actually happening, not what was asked for. If the sender
        // refused the change the microphone is open however shut the gate
        // believes itself to be, and the meter must not claim otherwise.
        gateOpen: _gateEffective ? open : true,
        gateActive: _gateEffective,
        gateAvailable: _gateEffective,
      ),
    );
  }

  /// The state machine behind the avatar ring.
  ///
  /// Same hold as the gate, so the ring does not strobe on the gaps inside a
  /// sentence. A second instance rather than a reading of the first, because
  /// they answer different questions: this one says whether somebody is
  /// talking, and runs whether the gate is switched on or not.
  NoiseGate _indicatorFor(double thresholdDb) =>
      _indicator?.thresholdDb == thresholdDb
      ? _indicator!
      : (_indicator = NoiseGate(thresholdDb: thresholdDb));

  /// The microphone level in dB, from WebRTC's statistics.
  ///
  /// The fallback when the tap is not delivering. `media-source.audioLevel` is
  /// a linear 0..1 amplitude, so it becomes decibels the ordinary way and lands
  /// on the same scale the tap reports — a threshold means roughly the same
  /// thing either way. Roughly, and not exactly: one is an FFT band magnitude
  /// and the other a full-band amplitude, so the two are not calibrated
  /// against each other.
  Future<double?> _statsDb(lk.LocalAudioTrack track) async {
    final stats = await track.getSenderStats();
    final amplitude = stats?.audioSourceStats?.audioLevel;
    if (amplitude == null) return null;
    if (amplitude <= 0) return MicTap.silenceDb;
    return (20 * (math.log(amplitude) / math.ln10)).clamp(
      MicTap.silenceDb,
      MicTap.ceilingDb,
    );
  }

  Future<void> _sampleRemotesGuarded() async {
    _samplingRemotes = true;
    try {
      await _sampleRemotes();
    } catch (error, stack) {
      debugPrint('[voice] remote level sampling failed: $error\n$stack');
    } finally {
      _samplingRemotes = false;
    }
  }

  Future<void> _sampleRemotes() async {
    final room = _room;
    if (room == null) return;
    final run = _run;

    final audible = <String>{};
    final seen = <String>{};

    for (final participant in room.remoteParticipants.values) {
      for (final publication in participant.audioTrackPublications) {
        final track = publication.track;
        if (track is! lk.RemoteAudioTrack) continue;

        final key = '${participant.identity}|${publication.sid}';
        seen.add(key);

        final stats = await track.getReceiverStats();
        final energy = stats?.totalAudioEnergy;
        final duration = stats?.totalSamplesDuration;
        if (energy == null || duration == null) continue;

        final previous = _lastRemote[key];
        _lastRemote[key] = (energy: energy, duration: duration);
        if (previous == null) continue;

        final samples = duration - previous.duration;
        if (samples <= 0) continue;

        // RMS over the interval. The counters are cumulative, so this is the
        // average level of everything that arrived since the last look —
        // nothing can slip between two polls.
        final rms = math.sqrt((energy - previous.energy) / samples);
        final gain =
            playoutGain?.call(participant.identity, publication.source) ?? 1;
        if (gain > 0 && rms / gain > _audibleFloor) {
          audible.add(participant.identity);
        }
      }
    }

    // Runs beside the microphone tick rather than inside it, so a `stop` can
    // land during the awaits above. Reporting after it would light rings in a
    // call that has already ended.
    if (run != _run) return;

    _lastRemote.removeWhere((key, _) => !seen.contains(key));
    _reportAudible(audible);
  }

  lk.LocalAudioTrack? _localTrack() {
    final publications = _room?.localParticipant?.trackPublications.values;
    if (publications == null) return null;

    lk.LocalAudioTrack? found;
    for (final publication in publications) {
      // Screen-share audio is also a local audio track, and gating it would be
      // a strange thing to do to somebody's shared video.
      if (publication.source == lk.TrackSource.screenShareAudio) continue;
      final track = publication.track;
      if (track is! lk.LocalAudioTrack) continue;
      // Prefer one that says it is the microphone, but take any other audio
      // track rather than none: `source` is set by whoever published, and a
      // reading from the wrong-but-only track beats no meter at all.
      if (publication.source == lk.TrackSource.microphone) return track;
      found ??= track;
    }
    return found;
  }

  /// Opens or shuts the microphone without telling anybody.
  ///
  /// `mediaStreamTrack.enabled`, and deliberately neither of the two obvious
  /// alternatives:
  ///
  ///  * **Not LiveKit's `setMuted`.** Muting is signalled to the server and
  ///    drawn as a muted microphone by every other client, so gating through it
  ///    would make everyone's participant list flicker in time with the
  ///    speaker's breathing. Disabling the media track sends silence and says
  ///    nothing.
  ///  * **Not `Helper.setVolume(0)`.** That lands on
  ///    `AudioSourceInterface::SetVolume`, which libwebrtc implements for
  ///    *remote* sources — it is playout gain — and leaves as an empty base
  ///    method for a local capture source. The call would be accepted and do
  ///    nothing, which for a gate is the worst available failure: silently not
  ///    gating. And if it did work it would still be the wrong lever, because
  ///    automatic gain control is on by default and spends the next second or
  ///    two pulling the level back up.
  ///
  /// A hard cut rather than a ramp is fine here, and that is the hold's doing:
  /// the gate closes [kGateHold] *after* the level drops, so the transition happens
  /// during silence rather than across a waveform. There is nothing to click.
  Future<void> _setMicrophoneOpen(bool open, {int? run}) async {
    final track = _localTrack();
    if (track == null) return;

    final sender = track.sender;
    final senderId = sender?.senderId;

    // A new sender starts active and knows nothing about the gate, so the
    // shortcut below is only valid while we are talking about the same one.
    if (senderId != _muzzledSenderId) {
      _muzzled = false;
      _muzzledSenderId = senderId;
      _gateEffective = true;
    }

    if (open == !_muzzled) return;

    // Before the sender is shut, something else must be keeping the device
    // recording — or the tap goes dark with it and the gate never opens
    // again. If that cannot be arranged, the gate does not close at all: an
    // unwanted noise reaching the call is a nuisance, a microphone that
    // silently never comes back is not.
    if (!open && sender != null) {
      final kept = await _keeper.keep(track.mediaStreamTrack);
      if (run != null && run != _run) {
        // `stop` ran while the keeper was starting: it has reopened the
        // sender and released the keeper, and shutting the one or keeping the
        // other now would outlive the call.
        await _keeper.release();
        return;
      }
      if (!kept) {
        if (_gateEffective) {
          debugPrint(
            '[voice] the gate cannot close: nothing would keep the microphone '
            'being read while it was shut',
          );
        }
        _gateEffective = false;
        return;
      }
    }

    _muzzled = !open;

    try {
      if (sender != null) {
        // Deactivate the RTP encoding, leaving the track attached.
        //
        // This is the third mechanism tried, and the first that can work. The
        // other two both stopped the measurement along with the audio:
        //
        //  * `mediaStreamTrack.enabled = false` stops a track feeding its
        //    sinks, and the tap is one of them.
        //  * `sender.replaceTrack(null)` detaches the track — and WebRTC only
        //    runs the capture pipeline while a sender is consuming it, so the
        //    microphone stops being read at all. Observed: the gate closed,
        //    went blind, and had to be rescued by the fail-safe every time.
        //
        // Setting `active: false` on the encoding leaves the track attached
        // and the capture running — the encoder still pulls audio, the tap
        // still sees it — while nothing is put on the wire. Which is the whole
        // requirement: stop sending without stopping listening.
        final parameters = sender.parameters;
        // See `gate_encodings.dart`: an audio sender frequently reports no
        // encodings at all, and handing that straight back is a request that
        // sets nothing and still reports success.
        parameters.encodings = gateEncodings(parameters, open: open);
        final applied = await sender.setParameters(parameters);

        // The one result that used to be thrown away. A refusal here is the
        // gate being ignored, and the difference between that and a working
        // gate is inaudible from this end — which is exactly why it has to be
        // said out loud rather than inferred.
        if (!applied) {
          if (_gateEffective) {
            debugPrint(
              '[voice] the sender refused to ${open ? 'reopen' : 'close'} the '
              'gate; audio is still being sent. The breakpoint cannot work on '
              'this build.',
            );
          }
          _gateEffective = false;
        } else {
          _gateEffective = true;
        }
      } else {
        // No sender yet — publishing has not finished. Nothing is being sent
        // anyway, so there is nothing to gate.
        track.mediaStreamTrack.enabled = open && !_ending;
      }
    } catch (error) {
      // Never stay shut on a failure: an unsent word is recoverable, a
      // microphone stuck closed by an error nobody saw is not.
      debugPrint(
        '[voice] could not ${open ? 'open' : 'close'} the gate: $error',
      );
      _muzzled = false;
      _gateEffective = false;
    }
  }

  Future<void> _openMicrophone() => _setMicrophoneOpen(true);

  /// Applies the push-to-talk key at once, without waiting for the next tick.
  ///
  /// The tick would get there within ten milliseconds, but that is ten
  /// milliseconds of the first syllable — and a tick can be held up behind a
  /// slow platform call. A key press is a deliberate act and should be heard
  /// from its first instant.
  void applyPushToTalk() {
    final track = _localTrack();
    // Never against a muted track: unmuting is LiveKit's to do, and switching
    // the track back on here would undo somebody's mute.
    if (track == null || track.muted) return;
    _applyTalk(track, readGateSettings());
  }

  /// Switches the capture track on or off for push to talk.
  ///
  /// `mediaStreamTrack.enabled`, which the level gate cannot use — it blinds
  /// the tap, and the gate needs the tap to know when to reopen. Push to talk
  /// does not: the key decides, not the level. And it is the right lever here
  /// for the reason the gate avoids LiveKit's mute too: a disabled track sends
  /// silence and tells nobody, so other people's lists do not flicker a muted
  /// microphone in time with somebody's key.
  void _applyTalk(lk.LocalAudioTrack track, GateSettings settings) {
    if (_ending) {
      // Also one that a restart under way at the time has only now put in.
      final media = track.mediaStreamTrack;
      if (media.enabled) media.enabled = false;
      return;
    }
    final open = !settings.pushToTalk || settings.talking;
    if (open) {
      _openTalk();
      // A track published already shut (push to talk up at the moment it
      // went out) was switched off before this sampler knew it; held key,
      // it opens all the same. Never a muted one: see [applyPushToTalk].
      if (settings.pushToTalk &&
          !track.muted &&
          !track.mediaStreamTrack.enabled) {
        track.mediaStreamTrack.enabled = true;
      }
      return;
    }
    final media = track.mediaStreamTrack;
    if (!identical(_talkShut, media)) _openTalk();
    if (media.enabled) media.enabled = false;
    _talkShut = media;
  }

  void _openTalk() {
    final shut = _talkShut;
    _talkShut = null;
    if (shut != null && !shut.enabled && !_ending) shut.enabled = true;
  }
}
