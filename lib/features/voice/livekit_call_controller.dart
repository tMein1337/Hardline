// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
// Prefixed: flutter_webrtc exports a `MediaDevices` that collides with
// webrtc_interface's, and we only need `Helper` from it here.
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:matrix/matrix.dart';

import '../../core/matrix/group_chats.dart';
import '../../core/matrix/plain_sends.dart';
import '../../core/util/display_name.dart';
import 'audio_devices_provider.dart';
import 'call_encryption_manager.dart';
import 'call_sounds.dart';
import 'call_logging.dart';
import 'call_quality.dart';
import 'live_participant.dart';
import 'loopback_audio.dart';
import 'stream_bandwidth.dart';
import 'delayed_leave.dart';
import 'livekit_token_service.dart';
import 'focus_policy.dart';
import 'join_failure.dart';
import 'audio_device_wake.dart';
import '../../core/platform/browser_media.dart'
    if (dart.library.js_interop) '../../core/platform/browser_media_web.dart';
import 'audio_level_sampler.dart';
import 'call_view_prefs.dart';
import 'matrix_rtc_membership.dart';
import 'mute_announcer.dart';
import 'noise_filter.dart';
import 'noise_gate.dart';
import 'ordered_writes.dart';
import 'push_to_talk.dart';
import 'speaking_participants.dart';
import 'sticky_events.dart';
import 'voice_joinability.dart';
import 'voice_prefs_state.dart';
import 'wayland_screencast.dart';
import '../../l10n/l10n.dart';

/// Whether the microphone is captured with WebRTC's echo cancellation, noise
/// suppression and automatic gain control. Always true outside tests.
///
/// The call tests drive the microphone with a synthetic voice, and noise
/// suppression treats a voice that regular as noise: within a second or two it
/// had pulled the test's words down until the other end heard a murmur and the
/// gate read them as quiet. What is under test there is the gate, not the
/// suppressor, so those tests switch processing off. People talking are not
/// suppressed this way, and keep it on.
@visibleForTesting
bool debugMicAudioProcessing = true;

enum CallStatus { idle, joining, connected, leaving, failed }

/// One screen this client is currently sharing.
///
/// A record of a publication rather than the publication itself, for the reason
/// `CallVideoFeed` gives: LiveKit's objects are mutable and comparing them is
/// meaningless. The two sids are what stopping a share needs, and they are what
/// distinguishes one share from another now that there can be several.
@immutable
class LocalShare {
  const LocalShare({
    required this.sourceId,
    required this.label,
    required this.videoSid,
    required this.audioSid,
    this.videoTrack,
    this.audioTrack,
  });

  /// The capture source the picker returned. Opaque, and the only thing that
  /// can tell two shares of the same monitor apart before either is published.
  final String sourceId;

  /// The window or monitor title, for the menu that stops one of several.
  final String label;

  final String videoSid;

  /// The paired loopback capture, when system audio was requested *and* Windows
  /// produced one. Null is ordinary, not an error.
  final String? audioSid;

  /// The tracks behind the sids. A full reconnect publishes the same tracks
  /// again under new sids.
  final lk.LocalVideoTrack? videoTrack;
  final lk.LocalAudioTrack? audioTrack;

  LocalShare withVideoSid(String sid) => LocalShare(
    sourceId: sourceId,
    label: label,
    videoSid: sid,
    audioSid: audioSid,
    videoTrack: videoTrack,
    audioTrack: audioTrack,
  );

  LocalShare withAudio(String? sid, lk.LocalAudioTrack? track) => LocalShare(
    sourceId: sourceId,
    label: label,
    videoSid: videoSid,
    audioSid: sid,
    videoTrack: videoTrack,
    audioTrack: track,
  );
}

/// Recovers the Matrix user id from a LiveKit participant identity.
///
/// `lk-jwt-service`'s legacy endpoint builds the identity as
/// `matrixUserId + ":" + deviceId`, e.g. `@bob:example.org:ABCDEFGH`. Splitting
/// on the *last* colon is essential — a Matrix id contains one itself, so
/// splitting on the first would yield `@bob`.
///
/// Falls back to the raw identity when it does not look like one of ours,
/// which keeps a participant from a different client from vanishing entirely.
String matrixUserIdOf(String identity) {
  final lastColon = identity.lastIndexOf(':');
  if (lastColon <= 0) return identity;
  final candidate = identity.substring(0, lastColon);
  return candidate.startsWith('@') && candidate.contains(':')
      ? candidate
      : identity;
}

/// Recovers the Matrix device id from a LiveKit participant identity.
///
/// The counterpart to [matrixUserIdOf] — everything after the last colon.
/// Returns an empty string when the identity is not one of ours, which the
/// preferences treat as a device of its own.
String matrixDeviceIdOf(String identity) {
  final lastColon = identity.lastIndexOf(':');
  if (lastColon <= 0) return '';
  final userId = identity.substring(0, lastColon);
  if (!userId.startsWith('@') || !userId.contains(':')) return '';
  return identity.substring(lastColon + 1);
}

/// How long before a published membership expires that we republish it.
///
/// Memberships carry `expires` (4h by default). Republishing well before the
/// deadline means a missed refresh — a suspended laptop, a flaky network — has
/// a second chance before other clients drop us from their participant lists.
const _membershipRefreshLead = Duration(minutes: 30);

/// How long hanging up waits for the homeserver to take the withdrawal before
/// it disconnects anyway. The scheduled withdrawal or the stale-membership
/// sweep then does the rest.
const _clearMembershipTimeout = Duration(seconds: 5);

/// The SDK's limit for a request: one that schedules or puts off a withdrawal
/// may reach the server this long after a hang-up.
const _requestTimeout = Duration(seconds: 35);

/// How long the end of a hang-up waits for the scheduled one to be cancelled.
const _disarmTimeout = Duration(seconds: 2);

/// How long ICE is given to find a working path before the join is abandoned.
///
/// livekit's own default is **10 seconds**, and that is too tight to survive an
/// SFU advertising an ICE server that no longer exists — which is not a rare
/// misconfiguration, and is exactly what a server on a rotating residential IP
/// produces after every rotation.
///
/// A dead STUN/TURN address does not refuse, it drops. The RFC 5389
/// retransmission schedule then spends around 39 seconds giving up on it, and
/// candidate gathering is still dragging that behind it when a 10 second budget
/// expires — so a call that would have connected over a perfectly good direct
/// path is reported as "no media connection" instead. Browsers do not do this;
/// they sit on "connecting" and let ICE finish, which is why the same call can
/// work in a browser-based client and fail here.
///
/// 30 seconds is chosen to clear that retransmission window with room to spare.
/// It costs nothing when the path is good — ICE connects in well under a second
/// on a healthy network — and it is only ever paid by a call that was going to
/// fail anyway. The footer says "Connecting…" throughout, and hanging up is
/// always available.
const _iceConnectionTimeout = Duration(seconds: 30);

/// Owns the one call this client is in.
///
/// A `ChangeNotifier` for the same reason `TimelineController` is one: call
/// state is mutable and high-frequency, and value-equality snapshots would be
/// all cost and no benefit.
///
/// **It deliberately breaks the codebase's usual reactivity rule.** Everything
/// else derives from `matrixTickProvider`, which debounces 120ms with a 500ms
/// max wait — right for a room list, wrong for a mute button. This listens to
/// LiveKit's own event stream instead and never touches the tick.
///
/// Unlike `timelineControllerProvider` it is app-scoped and never auto-disposed,
/// because a call has to survive switching rooms and spaces.
///
/// ## Two halves that must stay in sync
///
/// A MatrixRTC call is two independent systems:
///
///  * **Matrix room state** (`org.matrix.msc3401.call.member`) says who *claims*
///    to be in the call. This is what non-participants see.
///  * **LiveKit** carries the actual media.
///
/// Nothing enforces agreement between them. If we connect to LiveKit but fail
/// to publish state, we are audible to people already in the call but invisible
/// to everyone else. If we publish state but fail to connect, we appear in the
/// channel as a participant nobody can hear. Order matters, and both directions
/// are handled explicitly below.
class LiveKitCallController extends ChangeNotifier {
  LiveKitCallController({
    required this.client,
    required this.tokenService,
    required this.readPrefs,
    this.playSound = playCallSound,
  }) {
    pushToTalk.addListener(_onPushToTalk);
    assert(() {
      liveInstanceCount++;
      return true;
    }());
  }

  final Client client;
  final LiveKitTokenService tokenService;

  /// Reads the current settings on demand.
  ///
  /// A callback rather than a stored value so the controller always sees the
  /// latest preferences without having to be rebuilt — and so it stays free of
  /// Riverpod, which keeps it testable.
  final VoicePrefsState Function() readPrefs;

  /// Plays a join or leave cue. Replaceable so a test can listen instead.
  ///
  /// Whether a cue is wanted at all is decided here, in [_cue], against the
  /// settings — this only makes the noise.
  final void Function(CallSound sound, double volume) playSound;

  /// Persist hooks, wired by the provider.
  ///
  /// Callbacks rather than a direct dependency on the prefs notifier for the
  /// same reason as [readPrefs]: this class stays testable without Riverpod.
  void Function(bool muted)? onSelfMuteChanged;
  void Function(bool deafened)? onDeafenChanged;

  /// Debug-only leak counter. Should never exceed 1.
  @visibleForTesting
  static int liveInstanceCount = 0;

  /// Who is audible right now, kept off this class's own notifications.
  ///
  /// LiveKit reports speaker changes as often as the conversation changes hands
  /// — several times a second in a lively call. Routing that through
  /// `notifyListeners()` would repaint the call stage and the voice footer at
  /// that rate, and neither of them draws who is speaking; it would also pull
  /// the sidebar into the same churn once the participant rows started
  /// listening. A separate notifier keeps the cost where the information is
  /// used, and [SpeakingParticipants] compares by value so a re-report of the
  /// same speakers is not a change at all.
  final ValueNotifier<SpeakingParticipants> speaking = ValueNotifier(
    const SpeakingParticipants.silent(),
  );

  /// What the microphone is picking up, and what the gate is doing about it.
  ///
  /// Separate from [speaking] for the same reason that one is separate from
  /// `notifyListeners()`: it changes ten times a second while a call is up, and
  /// the only thing that wants it at that rate is the meter in the settings
  /// pane, which is usually not on screen.
  final ValueNotifier<MicLevel> micLevel = ValueNotifier(const MicLevel.none());

  /// Whether the push-to-talk key is held, tail included.
  ///
  /// Fed by `PushToTalkBinder`, which watches the key; consulted only while
  /// [VoicePrefsState.pushToTalkActive]. Owned here because the microphone it
  /// opens is.
  late final PushToTalkLatch pushToTalk = PushToTalkLatch(
    releaseDelay: () => Duration(milliseconds: readPrefs().pushToTalkReleaseMs),
  );

  void _onPushToTalk() {
    if (_disposed) return;
    _levels.applyPushToTalk();
  }

  /// Measures levels on this machine, and gates the microphone.
  late final _levels = AudioLevelSampler(
    readGateSettings: () {
      final prefs = readPrefs();
      final talk = prefs.pushToTalkActive;
      return GateSettings(
        // Push to talk replaces the level gate while it is in force.
        enabled: prefs.noiseGate && !talk,
        thresholdDb: prefs.micThresholdDb,
        gainDb: prefs.micGainDb,
        pushToTalk: talk,
        talking: pushToTalk.value,
      );
    },
    // A browser's volume is the audio element's, after the statistics.
    playoutGain: (identity, source) => kIsWeb
        ? 1
        : _playbackVolume(
            readPrefs(),
            identity,
            screen: source == lk.TrackSource.screenShareAudio,
          ),
    onMicLevel: (level) {
      if (_disposed) return;
      micLevel.value = level;
      _publishSpeaking();
    },
    onAudible: (identities) {
      if (_disposed) return;
      _audible = identities;
      _publishSpeaking();
    },
  );

  /// The remote identities currently making a sound, from [_levels].
  Set<String> _audible = const {};

  lk.Room? _room;
  lk.EventsListener<lk.RoomEvent>? _listener;
  Timer? _refreshTimer;

  /// Logs how the call sounds while it runs. See [CallQualityLog].
  late final _quality = CallQualityLog(
    verbose: () => readPrefs().verboseCallLog,
  );
  bool _disposed = false;

  /// Null when no call is up, or when the homeserver has no MSC4140 support.
  DelayedLeave? _delayedLeave;

  /// Null in unencrypted rooms, where there are no media keys to exchange.
  CallEncryptionManager? _encryption;
  StreamSubscription<({String roomId, StrippedStateEvent state})>?
  _membershipSubscription;

  CallStatus _status = CallStatus.idle;
  String? _roomId;
  String? _error;

  /// The sentence behind [_error], for a tooltip.
  ///
  /// Separate because the call bar is one clipped line in a narrow sidebar: a
  /// message long enough to say which of the four systems in a join gave up
  /// would be ellipsised into uselessness there.
  String? _errorDetail;
  bool _micMuted = false;
  bool _deafened = false;

  /// What the microphone was doing before deafening, so undeafening restores
  /// it rather than unconditionally switching it on.
  bool _micMutedBeforeDeafen = false;

  /// Which [join] is the current one. Bumped by every join, and by [leave].
  ///
  /// A join is a long chain of awaits — a token fetch, the SFU connection
  /// with its thirty-second ICE budget, the media key — and hanging up while
  /// it is "Connecting…" runs [leave] in the middle of it. Leave tears down
  /// what exists at that moment and reports idle; the join used to carry on
  /// regardless, connect, publish the microphone and report connected, with
  /// no room id left to withdraw the membership by on the next leave. A
  /// second join started once the first one's leave had finished created a
  /// second LiveKit room beside it, and the first was never disconnected.
  ///
  /// So a join checks after every await that it is still the current one, and
  /// one that is not discards what it created and leaves the controller alone.
  int _joinGeneration = 0;

  /// Coalescing guard for [_reapplyAudioState]; see its doc comment.
  bool _reapplyInFlight = false;
  bool _reapplyDirty = false;

  CallStatus get status => _status;
  String? get roomId => _roomId;
  String? get error => _error;
  String? get errorDetail => _errorDetail;
  bool get micMuted => _micMuted;

  /// Whether the browser refused the microphone, so the call goes on
  /// without it: everyone else can still be heard. Web only; the desktop asks
  /// its operating system, which a call cannot be refused by in the same way.
  bool get micBlocked => _micBlocked;
  bool _micBlocked = false;

  /// Why [micBlocked]: refused, missing or held by another program. Picks
  /// what the card tells the person to do.
  MicProblem get micProblem => _micProblem;
  MicProblem _micProblem = MicProblem.refused;

  /// Whether to show `MicBlockedCard`: the microphone is blocked and "Listen
  /// only" has not put the card away.
  bool get showMicBlocked => _micBlocked && !_listenOnly;

  /// Whether the browser keeps the call silent until the page is tapped.
  bool get audioBlocked => kIsWeb && !(_room?.canPlaybackAudio ?? true);

  /// Plays the call's audio after the browser held it back. Called from a
  /// tap, which is what the browser waits for.
  Future<void> resumeAudio() async {
    if (!audioBlocked) return;
    await _room?.startAudio();
  }

  /// When this client joined the call it is in, for the clocks on a phone.
  DateTime? get connectedSince => _connectedSince;
  DateTime? _connectedSince;
  bool _listenOnly = false;

  /// Puts the card about the blocked microphone away for this call.
  void listenOnly() {
    _listenOnly = true;
    notifyListeners();
  }

  /// Brings the card about the blocked microphone back, from the mic button.
  void showMicBlockedCard() {
    _listenOnly = false;
    notifyListeners();
  }

  /// The output device chosen in a browser, applied to every audio element.
  String? _browserOutput;
  bool get deafened => _deafened;
  bool get isInCall => _status == CallStatus.connected;

  bool isInCallFor(String roomId) => isInCall && _roomId == roomId;

  /// The microphone bitrate the call was joined with, in kbit/s; null outside
  /// a call. [VoicePrefsState.micBitrateKbps] is read on joining, so a choice
  /// made since then waits for the next call.
  int? get callMicBitrateKbps {
    if (!isInCall) return null;
    final encoding = _room?.roomOptions.defaultAudioPublishOptions.encoding;
    return encoding == null ? null : encoding.maxBitrate ~/ 1000;
  }

  /// The live LiveKit room, for UI that renders participants and tracks.
  lk.Room? get liveKitRoom => _room;

  /// The round trip to the SFU in milliseconds, for the ping in the top bar.
  /// Null outside a call or before WebRTC has measured one.
  Future<int?> roundTripMs() => currentRoundTripMs(_room);

  /// Joins the call in [matrixRoomId], switching rooms if already in another.
  ///
  /// Switching is a leave followed by a join rather than two overlapping
  /// connections: the SFU token is scoped to one room, and staying in the old
  /// call would leave a membership advertised in a channel we are no longer
  /// listening to — other people would keep seeing us there and wonder why we
  /// never answer.
  Future<void> join(String matrixRoomId) async {
    // A join or leave already in flight owns the state machine; a second one
    // racing it would interleave connect and disconnect unpredictably.
    if (_status == CallStatus.joining || _status == CallStatus.leaving) return;

    // Already here — nothing to do, and tearing down to rebuild the same call
    // would just drop the audio for a moment.
    if (isInCall && _roomId == matrixRoomId) return;

    // Keyed on the LiveKit room rather than on `isInCall`, so a connection left
    // over from a failed join is torn down too. Overwriting `_room` without
    // disconnecting would leak the old connection and keep its membership
    // published.
    if (_room != null) {
      final leaving = leave();
      final generation = _joinGeneration;
      await leaving;
      // Hung up while switching: that ends the switch too.
      if (_disposed || generation != _joinGeneration) return;
    }

    final room = client.getRoomById(matrixRoomId);
    if (room == null) return;

    final generation = ++_joinGeneration;
    // Throws once this join has been overtaken; see [_joinGeneration]. Called
    // after every await below, before the result is acted on.
    void ensureCurrent() {
      if (_disposed || generation != _joinGeneration) {
        throw const _JoinAbandoned();
      }
    }

    _status = CallStatus.joining;
    _republishOnceConnected = false;
    _roomId = matrixRoomId;
    _error = null;
    _errorDetail = null;
    notifyListeners();

    // Declared out here so the catch can still reach it. `_room` is only
    // assigned once `connect` has returned, which is exactly the case a failed
    // connection is not — and the peer connections carrying the answer are
    // destroyed by the teardown a moment later.
    lk.Room? attempted;
    // What an abandoned join has to put right itself, because [leave] could
    // not see it. See `_discardAbandonedJoin`.
    lk.EventsListener<lk.RoomEvent>? listener;
    var adopted = false;
    var levelsStarted = false;
    var membershipSent = false;
    final timer = CallStepTimer('join');

    try {
      await room.postLoad();
      ensureCurrent();
      timer.step('loading the room');

      if (joinabilityOf(room) == VoiceJoinability.forbidden ||
          joinabilityOf(room) == VoiceJoinability.notJoined) {
        throw _VoiceUserError(l10n.doNotHavePermissionJoin);
      }

      // Whether this join is the one that starts the call. Read here, before
      // our own membership is published, because afterwards it never is.
      final wasEmpty = liveMembershipsOf(room).isEmpty;

      // Reuse the SFU everyone else is already on. Picking our own focus would
      // put us in a different LiveKit room with the same name on a different
      // server — we would connect successfully and hear nobody, which is far
      // harder to diagnose than a clean failure.
      final focus = _resolveFocus(room);
      if (focus == null) {
        throw _VoiceUserError(l10n.noCallServerConfigured);
      }

      // Without encryption if that is not known yet, as right after ignoring
      // somebody.
      if (!room.encrypted && room.mayBeEncrypted) {
        throw _VoiceUserError(l10n.syncNotReady);
      }

      // Media encryption mirrors the Matrix room: an encrypted room gets
      // encrypted frames, an unencrypted one does not. Turning it on
      // unilaterally would make us undecodable to everyone else in the call,
      // since they follow the same rule.
      //
      // Parameters have to match Element Call's exactly — see
      // `createMatrixRtcKeyProvider` for why the defaults do not.
      //
      // Started alongside the token fetch rather than after it. The token is
      // two network round trips and the key provider is local work; nothing
      // links them, so waiting for one before beginning the other was simply
      // adding the two together.
      final credentialsFuture = tokenService.fetch(
        serviceUrl: focus.serviceUrl,
        roomId: matrixRoomId,
      );
      final keyProviderFuture = room.encrypted
          ? createMatrixRtcKeyProvider()
          : Future<lk.BaseKeyProvider?>.value();

      final credentials = await credentialsFuture;
      timer.step('fetching the SFU token');
      final keyProvider = await keyProviderFuture;
      ensureCurrent();
      timer.step('creating the key provider');

      final lkRoom = attempted = lk.Room(
        roomOptions: lk.RoomOptions(
          encryption: keyProvider == null
              ? null
              : lk.E2EEOptions(keyProvider: keyProvider),
          // Both default to false, and both matter the moment the call grid
          // draws more than one video. `adaptiveStream` asks the SFU for a
          // layer matching the size a tile is actually rendered at, instead of
          // pulling 1080p for a thumbnail; `dynacast` stops *us* encoding
          // layers nobody has subscribed to. Without them a nine-tile grid
          // costs nine full-resolution streams for a screenful of postage
          // stamps.
          adaptiveStream: true,
          dynacast: true,
          // Without this livekit_client sends the microphone at 48 kbit/s
          // (`AudioEncoding.presetMusic`). A screen share's audio has options
          // of its own, [kScreenAudioPublishOptions].
          defaultAudioPublishOptions: lk.AudioPublishOptions(
            encoding: lk.AudioEncoding(
              maxBitrate: readPrefs().micBitrateKbps * 1000,
            ),
          ),
        ),
      );
      _listener = listener = lkRoom.createListener();
      _attachListeners();

      await lkRoom.connect(
        credentials.url,
        credentials.token,
        connectOptions: const lk.ConnectOptions(
          timeouts: lk.Timeouts(
            connection: _iceConnectionTimeout,
            // Everything else stays at livekit's defaults; only the ICE budget
            // was too small to absorb a dead ICE server.
            debounce: Duration(milliseconds: 20),
            publish: Duration(seconds: 10),
            subscribe: Duration(seconds: 10),
            peerConnection: Duration(seconds: 10),
            iceRestart: Duration(seconds: 10),
          ),
        ),
      );
      ensureCurrent();
      // From here [leave] can see the room, and its teardown is what
      // disconnects it — along with the encryption assigned below.
      _room = lkRoom;
      adopted = true;
      _quality.start(lkRoom);
      timer.step('connecting to the SFU');

      // Completes when it is safe to publish audio. Already complete in an
      // unencrypted room, where there is no key to wait for.
      var keyReady = Future<void>.value();

      if (keyProvider != null) {
        // Started before publishing anything: our first frames must already be
        // encrypted with a key the others have.
        final encryption = CallEncryptionManager(
          client: client,
          keyProvider: keyProvider,
          roomId: matrixRoomId,
          // The identity LiveKit actually assigned us, not one rebuilt from
          // the Matrix ids — a key filed under the wrong identity fails
          // silently.
          localIdentity: lkRoom.localParticipant?.identity ?? '',
          onOwnKeyIndexChanged: (index) async =>
              lkRoom.e2eeManager?.setKeyIndex(index),
        );
        _encryption = encryption;

        // Started here, awaited further down, and the gap between the two is
        // the whole of this optimisation.
        //
        // `start` sends our first key to everyone in the call and then adopts
        // it. Sending is a to-device round trip through the homeserver (plus a
        // device-key lookup for anyone new to us), and it runs alongside the
        // device setup below, which needs several platform round trips of its
        // own. There is no fixed wait on this path any more: only a key
        // *rotation* waits before use, because only then is there working
        // audio that a key still in flight could interrupt.
        //
        // The ordering guarantee is unchanged: the microphone is still not
        // published until this future completes, so nothing goes out before
        // the key is live.
        keyReady = encryption.start(liveMembershipsOf(room));

        // Key rotation is driven by Matrix room state, not by LiveKit: someone
        // is "gone" when they withdraw their membership, which can happen
        // before or after their SFU connection drops.
        _membershipSubscription = client.onRoomState.stream
            .where((update) => update.roomId == matrixRoomId)
            .where(
              (update) => affectsCallMemberships(
                // The SDK may have replaced the one this join began with.
                client.getRoomById(matrixRoomId) ?? room,
                update.state,
              ),
            )
            .listen((_) {
              final current = client.getRoomById(matrixRoomId);
              if (current == null) return;
              // Returns immediately; the manager coalesces the burst itself.
              encryption.onMembershipsChanged(liveMembershipsOf(current));
            });
      }

      // The audio devices stay awake from choosing them until the microphone
      // is published. Let go of in between, as they were in a call nobody else
      // was in yet, they came back up on the system default, and the output
      // chosen in the settings was silently not the one used.
      // What the microphone is opened with, for the noise filter: the
      // settings may change before it is published.
      late final MicSuppression suppression;
      final publication = await withAudioDevicesAwake(hold: true, () async {
        // Before publishing, not after: the track captures from whichever
        // device is selected at the moment it is created, so selecting
        // afterwards would require restarting it and the first seconds would
        // come from the wrong microphone.
        await applyAudioDevices();
        ensureCurrent();
        timer.step('selecting audio devices');
        final captureOptions = await _micCaptureOptions();
        ensureCurrent();
        // Before the microphone, so that its first sound is filtered.
        suppression = _micSuppression();
        await _holdNoiseFilter(suppression, reopened: false);
        ensureCurrent();
        timer.step('resolving the microphone');

        // The first key, sent and adopted. See where `keyReady` is assigned:
        // everything above this line ran while it was being sent.
        await keyReady;
        ensureCurrent();
        timer.step('waiting for the media key');

        // Microphone only. Camera and screenshare are opt-in later; grabbing
        // the camera to join a voice channel would light the hardware
        // indicator for no reason.
        return _publishMicrophone(lkRoom, captureOptions);
      });
      ensureCurrent();
      if (publication == null) {
        // Not fatal — we may still want to listen — but it means nobody can
        // hear us, and silence is otherwise indistinguishable from everyone
        // being quiet.
        debugPrint('[voice] WARNING: microphone did not publish');
      } else {
        // Open now, and WebRTC told how it is suppressed.
        await _holdNoiseFilter(suppression);
        ensureCurrent();
      }
      timer.step('publishing the microphone');

      // After the microphone is published: the sampler measures the track and
      // has nothing to look at before there is one. Awaited, because `start`
      // stops any previous run first and that teardown clears the room.
      levelsStarted = true;
      await _levels.start(lkRoom);
      ensureCurrent();
      timer.step('starting the level sampler');

      // A browser names its devices only once it has given the microphone:
      // the stored choices could not be matched before. After the sampler
      // started, because switching restarts the track and the sampler is
      // what holds it silent while push to talk is up. Also listen only:
      // some browsers name the outputs without the microphone.
      if (kIsWeb) {
        await applyAudioDevices();
        ensureCurrent();
      }

      logDiagnostics('after connect');

      // Media is up, so publish state last: a participant others can hear but
      // cannot see is a better failure than the reverse.
      _activeFocus = focus;
      membershipSent = true;
      final sentDeafened = _deafened;
      final publishedAt = DateTime.now();
      _memberSince = publishedAt;
      final membershipEventId = await _publishMembership(room, focus);
      ensureCurrent();
      timer.step('publishing the membership');

      // Only when we are the ones starting it. A ring is a doorbell, and
      // ringing it for a call already in progress would badge the room for
      // everybody every time one more person walked in.
      //
      // `wasEmpty` was read before our own membership went up, above.
      if (wasEmpty) unawaited(_sendRing(room, membershipEventId));
      _scheduleMembershipRefresh(room, focus);

      _status = CallStatus.connected;
      _connectedSince = DateTime.now();
      _micMuted = false;

      // Restore how the user left things last time. `persist: false` because
      // these values came *from* storage — writing them back would be a no-op
      // at best and could clobber a concurrent change at worst.
      final prefs = readPrefs();
      _deafened = prefs.deafened;
      _micMutedBeforeDeafen = prefs.selfMuted;
      if (prefs.selfMuted || prefs.deafened) {
        await setMicMuted(true, persist: false);
      }
      await _reapplyAudioState();
      // A hang-up in these last awaits is an ordinary leave of a connected
      // call, and has already been torn down; the cue and the delayed leave
      // below must not follow it.
      ensureCurrent();
      timer.step('restoring mute and volume');

      notifyListeners();
      _cue(CallSound.selfJoin);
      debugPrint('[voice] join: connected after ${timer.elapsedMs} ms');

      // Deliberately after the call is reported connected, and deliberately
      // not awaited. Neither of these gates being in the call:
      //
      //  * `_armDelayedLeave` cancels orphaned scheduled events, which is a
      //    paged loop of up to ten round trips against the homeserver. It
      //    tidies up after *previous* calls; making this one wait for it was
      //    the single largest avoidable delay of the join.
      //  * `logAudioDevices` is diagnostics, and enumerates both device lists
      //    again to produce them.
      unawaited(_armDelayedLeave(room, focus));
      _outlive(matrixRoomId, publishedAt);
      unawaited(logAudioDevices());

      // Something on the membership changed while it was being sent.
      if (_republishOnceConnected || _deafened != sentDeafened) {
        unawaited(_republishMembership());
      }
    } catch (error, stack) {
      // Whatever went wrong, a join that has been overtaken reports nothing:
      // the controller belongs to whoever overtook it.
      Future<void> discard() {
        debugPrint(
          '[voice] join of $matrixRoomId abandoned after ${timer.elapsedMs} ms'
          '${error is _JoinAbandoned ? '' : ' ($error)'}',
        );
        return _discardAbandonedJoin(
          matrixRoomId,
          room: attempted,
          listener: listener,
          adopted: adopted,
          levelsStarted: levelsStarted,
          membershipSent: membershipSent,
        );
      }

      if (_disposed || generation != _joinGeneration) return discard();
      debugPrint('[voice] joining $matrixRoomId failed: $error\n$stack');
      // Unconditional, unlike the rest of the call logging. A failed join is
      // already an event worth a dozen lines, this is the only place they can
      // be gathered — the peer connections do not survive the teardown below —
      // and gating them behind a setting means they are never there the one
      // time somebody needs them. The verbose switch drowns them in signalling
      // traffic rather than adding to them.
      await logIceCandidates(attempted);
      // Hung up meanwhile: that leave is tearing down, and a newer join may
      // follow it, so this one must not tear down as well.
      if (_disposed || generation != _joinGeneration) return discard();
      await _teardown(matrixRoomId);
      // A hang-up during the teardown has already said "idle", and a failure
      // reported over it would bring back an error for a call that is gone.
      if (generation != _joinGeneration) return;
      _status = CallStatus.failed;
      // Which of the four systems in a join gave up is the only useful thing
      // to know when one does, and reporting all of them as "could not join"
      // throws exactly that away — see `join_failure.dart`.
      final failure = error is _VoiceUserError
          ? JoinFailure(error.message, error.message)
          : describeJoinFailure(error);
      _error = failure.message;
      _errorDetail = failure.detail;
      notifyListeners();
    }
  }

  /// Leaves the call. A second call while the first is still tearing down
  /// waits for that one: a teardown of its own would finish later, and reset
  /// the room id and status of a call joined in between.
  Future<void> leave() {
    if (_leaving == null && _room == null && _status == CallStatus.idle) {
      return Future.value();
    }

    // Whatever join is in flight stops at its next await. See
    // [_joinGeneration].
    _joinGeneration++;

    return _leaving ??= _leave().whenComplete(() => _leaving = null);
  }

  /// The [leave] under way, if any.
  Future<void>? _leaving;

  Future<void> _leave() async {
    final matrixRoomId = _roomId;
    // Only a call that was actually up gets a leave cue. A join that failed
    // half way tears down through here too, and a "you left" sound after a
    // "could not join" error would say you had been in.
    final wasConnected = _status == CallStatus.connected;
    _status = CallStatus.leaving;
    notifyListeners();
    if (wasConnected) _cue(CallSound.selfLeave);

    final timer = CallStepTimer('leave');
    await _teardown(matrixRoomId, timer);

    _status = CallStatus.idle;
    _roomId = null;
    _micMuted = false;
    _cameraOn = false;
    // Cleared rather than unpublished: the room is gone by this point, so
    // there is nothing left to take down — only our record of it.
    // Portal captures are ours, not the room's, and keep running until
    // told to stop.
    for (final share in _shares) {
      unawaited(WaylandScreencast.stop(share.sourceId));
    }
    _shares.clear();
    _endedShareTracks.clear();
    // What still waits for the server in there belongs to the call just left.
    _shareSoundTurn = Future.value();
    _shareSoundTimer?.cancel();
    _shareSoundFailures = 0;
    if (!_disposed) notifyListeners();
    debugPrint('[voice] leave: done after ${timer.elapsedMs} ms');
  }

  /// Puts right what an overtaken [join] created and [leave] could not see.
  ///
  /// Only what that join made itself, and only where nothing newer has taken
  /// it over: by now a fresh join may own [_listener], [_room] and the level
  /// sampler.
  Future<void> _discardAbandonedJoin(
    String matrixRoomId, {
    required lk.Room? room,
    required lk.EventsListener<lk.RoomEvent>? listener,
    required bool adopted,
    required bool levelsStarted,
    required bool membershipSent,
  }) async {
    // The sampler's `start` may have finished after leave's `stop`, and would
    // keep measuring a room that is going away.
    if (levelsStarted && (_room == null || identical(_room, room))) {
      await _levels.stop();
    }
    // The join may have told it of a microphone it then never sent.
    if (_room == null || identical(_room, room)) {
      await NoiseFilter.close(this);
    }

    // A room [leave] saw is disconnected by its teardown. One it did not —
    // still connecting when the hang-up came — is ours to close, listener
    // first: its disconnect event would otherwise run [leave] again, against
    // whatever call is current by then.
    if (!adopted) {
      try {
        await listener?.dispose();
      } catch (_) {}
      if (identical(_listener, listener)) _listener = null;
      try {
        await room?.disconnect();
        await room?.dispose();
      } catch (error, stack) {
        debugPrint(
          '[voice] discarding an abandoned join failed: $error\n$stack',
        );
      }
    }

    // Our publish may have reached the homeserver after leave's withdrawal.
    // Withdrawn again, unless a newer join for this same room is under way
    // or up, which owns the state key now.
    final reclaimed =
        !_disposed &&
        _roomId == matrixRoomId &&
        (_status == CallStatus.joining || _status == CallStatus.connected);
    if (membershipSent && !reclaimed) {
      try {
        await _clearMembership(matrixRoomId);
      } catch (error, stack) {
        debugPrint('[voice] clearing membership failed: $error\n$stack');
      }
    }
  }

  /// Clears our membership and disconnects, in that order.
  ///
  /// State first: it is the half other people's clients render, so withdrawing
  /// it promptly is what makes us disappear from their channel list. A failure
  /// here must not prevent the disconnect, or we would keep sending audio while
  /// appearing to have left.
  Future<void> _teardown(String? matrixRoomId, [CallStepTimer? timer]) async {
    _micBlocked = false;
    _micProblem = MicProblem.refused;
    _listenOnly = false;
    // A prompt still open from this call answers for this call only; the
    // next one asks afresh.
    _retryingMicrophone = null;
    _connectedSince = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _quality.stop();
    _outliveOldLeave?.cancel();
    _muteAnnouncer.stop();

    // Before anything can fail. A ring left lit on a call that has ended is
    // worse than no ring at all — it says somebody is talking to you when
    // nobody is connected.
    // Reporting ends here too, or the next tick would light them again, and
    // our own last level with it.
    _levels.quiet();
    if (!_disposed) micLevel.value = const MicLevel.none();
    _audible = const {};
    if (!_disposed) speaking.value = const SpeakingParticipants.silent();

    _silence();

    // The state before everything that touches audio devices: a native call
    // that fails or hangs must not keep us listed in a call we have left.
    //
    // The heartbeat stops first, so it cannot republish what is cleared here.
    // The withdrawal scheduled on the server is cancelled only once ours went
    // through: until then it is what removes us if this does not.
    final delayedLeave = _delayedLeave;
    _delayedLeave = null;
    delayedLeave?.dispose();
    Future<void>? disarmed;
    if (matrixRoomId != null) {
      final withdrawal = _clearMembership(matrixRoomId);
      final stillArmed = (
        roomId: matrixRoomId,
        until: DateTime.now().add(_requestTimeout + kDelayedLeaveAfter),
      );
      if (delayedLeave != null) _stillArmed.add(stillArmed);
      disarmed =
          _disarmAfter(
            withdrawal,
            _membershipWrites.settled(matrixRoomId),
            delayedLeave,
          ).then((done) {
            if (done) _stillArmed.remove(stillArmed);
          });
      try {
        await withdrawal.timeout(_clearMembershipTimeout);
      } catch (error, stack) {
        debugPrint('[voice] clearing membership failed: $error\n$stack');
      }
      timer?.step('clearing the membership');
    }

    // Stopping the sampler also reopens the microphone, so a gate cannot
    // outlive the call it belonged to and leave the next one muted.
    try {
      await _levels.stop();
    } catch (error, stack) {
      debugPrint('[voice] stopping the level sampler failed: $error\n$stack');
    }
    if (!_disposed) speaking.value = const SpeakingParticipants.silent();
    timer?.step('stopping the level sampler');

    await _membershipSubscription?.cancel();
    _membershipSubscription = null;

    // Before the disconnect, so no key is generated for a call we are leaving.
    await _encryption?.dispose();
    _encryption = null;
    timer?.step('stopping encryption');

    try {
      await _listener?.dispose();
    } catch (_) {}
    _listener = null;

    try {
      await _room?.disconnect();
      timer?.step('disconnecting from the SFU');
      await _room?.dispose();
      timer?.step('disposing the room');
    } catch (error, stack) {
      debugPrint('[voice] disconnect failed: $error\n$stack');
    }
    _room = null;
    // After the room is gone, so that nothing tells it of this call again:
    // see [_holdNoiseFilter].
    await NoiseFilter.close(this);

    // Before a rejoin, whose membership it would clear. Last, because the
    // microphone is closed by now and one more slow request does no harm.
    await disarmed?.timeout(_disarmTimeout, onTimeout: () {});
    timer?.step('cancelling the delayed leave');
  }

  /// Stops everything we send at once. The disconnect that ends it for good
  /// comes only after the withdrawal, which can take seconds.
  void _silence() {
    final sent = _room?.localParticipant?.trackPublications.values;
    for (final publication in sent?.toList() ?? const []) {
      try {
        publication.track?.mediaStreamTrack.enabled = false;
      } catch (error) {
        debugPrint('[voice] silencing a track failed: $error');
      }
    }
  }

  /// The scheduled withdrawals of calls that are over, and until when each may
  /// still fire. Gone from here once cancelled.
  final _stillArmed = <({String roomId, DateTime until})>{};
  Timer? _outliveOldLeave;

  /// Publishes again from time to time while an old scheduled withdrawal may
  /// still clear the membership sent at [publishedAt]. Nothing would tell us if
  /// it did.
  void _outlive(String matrixRoomId, DateTime publishedAt) {
    _stillArmed.removeWhere((old) => old.until.isBefore(publishedAt));
    bool pending() => _stillArmed.any((old) => old.roomId == matrixRoomId);
    _outliveOldLeave?.cancel();
    if (!pending()) return;
    _outliveOldLeave = Timer.periodic(const Duration(seconds: 10), (timer) {
      if (!pending()) return timer.cancel();
      unawaited(_republishMembership());
      final now = DateTime.now();
      _stillArmed.removeWhere((old) => old.until.isBefore(now));
    });
  }

  /// Cancels the scheduled withdrawal once [withdrawal] has gone through and
  /// no earlier publish can list us again, which [settled] tells. Returns
  /// whether it can no longer fire.
  Future<bool> _disarmAfter(
    Future<void> withdrawal,
    Future<bool> settled,
    DelayedLeave? delayedLeave,
  ) async {
    try {
      await withdrawal;
      if (delayedLeave == null) return true;
      return await settled && await delayedLeave.disarm();
    } catch (error) {
      debugPrint('[voice] the delayed leave stays armed: $error');
      return false;
    }
  }

  /// Mutes or unmutes on the app's behalf. In a deafened call it is how the
  /// microphone comes back when it is undeafened.
  Future<void> applySelfMute(bool muted) async {
    if (_deafened) {
      _micMutedBeforeDeafen = muted;
    } else if (muted != _micMuted) {
      await setMicMuted(muted, persist: false);
    }
  }

  Future<void> setMicMuted(bool muted, {bool persist = true}) async {
    final participant = _room?.localParticipant;
    if (participant == null) return;
    // Refused by the browser earlier. An unmute the person asked for asks
    // the browser again, through the path that clears the blocked state and
    // starts the level meter. One the app makes on their behalf (undeafening
    // restores the old state) leaves it blocked: they may have chosen to
    // listen only.
    if (_micBlocked && !muted) {
      final before = _micMuted;
      _micMuted = false;
      if (persist) {
        // Remembered and heard like any unmute once the browser gave it;
        // the retry does both. Refused again, the earlier state stands: a
        // later "Try again" must not send a microphone they had muted.
        if (!await retryMicrophone() && _micBlocked) {
          _micMuted = before;
          notifyListeners();
        }
      } else {
        notifyListeners();
      }
      return;
    }
    try {
      // No `audioCaptureOptions` on the unmute: livekit reads them only for
      // `stopAudioCaptureOnMute` once a publication exists, and restarts the
      // track from the options it already holds. Passing them here looked like
      // it pinned the device and did nothing. `applyAudioDevices` is what
      // keeps those options current, including while muted.
      await participant.setMicrophoneEnabled(!muted);
      // Unmuting switches the track on; push to talk may want it off again.
      if (!muted) _levels.applyPushToTalk();
      final changed = _micMuted != muted;
      _micMuted = muted;
      // Only for a toggle the user made. `persist: false` is the app moving
      // the microphone on their behalf — restoring it on join, or as part of
      // deafening, which has its own cue.
      if (persist) {
        onSelfMuteChanged?.call(muted);
        if (changed) _cue(muted ? CallSound.mute : CallSound.unmute);
      }
      notifyListeners();
    } catch (error, stack) {
      debugPrint('[voice] mute toggle failed: $error\n$stack');
      // Unmuting asks the browser for the microphone again (muting stopped
      // the capture). Revoked, unplugged or taken since the join, that is
      // the same state as being refused at the join: the dead publication
      // goes, and the card says why and offers to ask again.
      final problem = kIsWeb && !muted ? microphoneProblemOf(error) : null;
      if (problem != null) await _microphoneLost(participant, problem);
    }
  }

  /// The browser would not give the microphone back mid-call: asked for
  /// again on an unmute or a device switch, it was refused, gone or held
  /// elsewhere. The same state as being refused at the join: the dead
  /// publication goes, and the card says why and offers to ask again. They
  /// had asked to be heard, so "Try again" brings it back live.
  Future<void> _microphoneLost(
    lk.LocalParticipant participant,
    MicProblem problem,
  ) async {
    _micBlocked = true;
    _micProblem = problem;
    _micMuted = false;
    _listenOnly = false;
    final sid = participant
        .getTrackPublicationBySource(lk.TrackSource.microphone)
        ?.sid;
    if (sid != null) {
      try {
        await participant.removePublishedTrack(sid);
      } catch (_) {}
    }
    notifyListeners();
  }

  /// Asks the browser for the microphone again, after it refused it.
  ///
  /// Returns whether it is published now. Still refused, the call stays
  /// listen only and [micBlocked] stays true.
  Future<bool> retryMicrophone() {
    // One prompt at a time: "Try again" and an unmute while the browser is
    // still asking would otherwise each publish a microphone.
    final pending = _retryingMicrophone;
    if (pending != null) return pending;
    late final Future<bool> retry;
    retry = _retryMicrophone().whenComplete(() {
      // Only its own: a call ended meanwhile may have a newer one running.
      if (identical(_retryingMicrophone, retry)) _retryingMicrophone = null;
    });
    return _retryingMicrophone = retry;
  }

  Future<bool>? _retryingMicrophone;

  Future<bool> _retryMicrophone() async {
    final room = _room;
    final participant = room?.localParticipant;
    if (room == null || participant == null || !_micBlocked) {
      return !_micBlocked;
    }
    // The browser's prompt can stay open for a long time; a call left or
    // replaced meanwhile is not this one's to change.
    final generation = _joinGeneration;
    bool current() => !_disposed && generation == _joinGeneration;
    // Created and published here rather than through
    // [_publishMicrophoneOnce], so that a track that arrives after the call
    // is gone can be stopped again: otherwise the browser would keep
    // recording, with its indicator up and no call to end it from.
    lk.LocalAudioTrack? track;
    lk.LocalTrackPublication? publication;
    Future<bool> drop() async {
      final sid = publication?.sid;
      if (sid != null) {
        try {
          await participant.removePublishedTrack(sid);
        } catch (_) {}
      }
      try {
        await track?.stop();
      } catch (_) {}
      return false;
    }

    try {
      final options = await _micCaptureOptions();
      if (!current()) return false;
      final suppression = _micSuppression();
      await _holdNoiseFilter(suppression, reopened: false);
      if (!current()) return false;
      track = await lk.LocalAudioTrack.create(options);
      if (!current()) return drop();
      // Silent before it is published, not after: muted, deafened or push
      // to talk up, not even the first packets may carry the room.
      if (_deafened ||
          _micMuted ||
          (readPrefs().pushToTalkActive && !pushToTalk.value)) {
        track.mediaStreamTrack.enabled = false;
      }
      try {
        publication = await participant.publishAudioTrack(track);
      } catch (_) {
        await drop();
        rethrow;
      }
      if (!current()) return drop();
      await _holdNoiseFilter(suppression);
      if (!current()) return drop();
      _micBlocked = false;
      // Published live; it stays that way only if nobody asked for silence
      // meanwhile. Deafened, or muted from the stored state at join, the
      // track goes quiet straight away.
      if (_deafened || _micMuted) {
        await setMicMuted(true, persist: false);
      }
      if (!current()) return false;
      await _levels.start(room);
      // Named only now: see the same step in `join`.
      await applyAudioDevices();
      // Switching to the stored device can lose it again (busy, gone); then
      // the card is back and nothing was won.
      if (!current() || _micBlocked) return false;
      // Heard now: remembered and cued like any unmute, whether it came
      // from the card or the mic button.
      if (!_micMuted && !_deafened) {
        onSelfMuteChanged?.call(false);
        _cue(CallSound.unmute);
      }
      notifyListeners();
      return true;
    } catch (error, stack) {
      if (!current()) return false;
      final problem = microphoneProblemOf(error);
      if (problem != null) {
        _micProblem = problem;
      } else {
        debugPrint(
          '[voice] asking for the microphone again failed: '
          '$error\n$stack',
        );
        _error = l10n.couldNotSwitchMicrophone;
        _errorDetail = null;
      }
      notifyListeners();
      return false;
    }
  }

  /// Silences everyone else, locally.
  ///
  /// Nothing about this goes on the wire — deafening is a property of *our*
  /// playback, not of the call. It also mutes our own microphone, the way
  /// clients commonly do, on the reasoning that someone who cannot hear the room
  /// should not be talking into it.
  Future<void> setDeafened(bool deafened) async {
    if (deafened != _deafened && _room != null) {
      // Before the work rather than after it: undeafening re-applies every
      // volume first, and the cue is the confirmation the hotkey was heard.
      _cue(deafened ? CallSound.deafen : CallSound.undeafen);
    }
    if (deafened) {
      _micMutedBeforeDeafen = _micMuted;
      _deafened = true;
      await setMicMuted(true, persist: false);
    } else {
      _deafened = false;
      // Restores what the microphone was doing beforehand. Unconditionally
      // unmuting here would switch on the microphone of someone who had
      // deliberately muted it before deafening.
      await setMicMuted(_micMutedBeforeDeafen, persist: false);
    }

    await _reapplyAudioState();
    onDeafenChanged?.call(deafened);
    notifyListeners();

    // Republished so other people can see it. Deafening is otherwise a purely
    // local matter — playback is ours — but "not listening" is exactly the
    // thing the rest of the call wants to know, and there is no other channel
    // for it: mute reaches the SFU as a publication flag, deafen reaches
    // nothing at all. Best-effort: failing to say so must not undeafen you.
    unawaited(_republishMembership());
  }

  /// Rewrites our membership state event with the current flags.
  ///
  /// A no-op outside a call: while leaving, it could land after the
  /// withdrawal and list us again. While joining, it waits for the join, which
  /// publishes on its own and may have done so already with older flags.
  Future<void> _republishMembership() async {
    if (_disposed) return;
    if (_status == CallStatus.joining) _republishOnceConnected = true;
    if (!isInCall) return;
    final roomId = _roomId;
    final focus = _activeFocus;
    if (roomId == null || focus == null) return;

    final room = client.getRoomById(roomId);
    if (room == null) return;

    try {
      await _publishMembership(room, focus);
    } catch (error, stack) {
      debugPrint('[voice] republishing membership failed: $error\n$stack');
    }
  }

  /// Tells the room when our microphone goes off or on.
  late final _muteAnnouncer = MuteAnnouncer(
    current: () => _nothingHeard,
    publish: () => unawaited(_republishMembership()),
  );

  /// What [kMutedKey] says about us. While joining, the stored state is not
  /// applied yet, but it is what the call is about to start with.
  bool get _nothingHeard {
    if (_micBlocked) return true;
    if (_status != CallStatus.joining) return _micMuted;
    final prefs = readPrefs();
    return prefs.selfMuted || prefs.deafened;
  }

  /// Whether [_republishMembership] was asked for during the join.
  bool _republishOnceConnected = false;

  /// The SFU this call settled on, kept so the membership can be republished
  /// when something on it changes, such as the deafened flag.
  LiveKitFocus? _activeFocus;

  bool _cameraOn = false;
  final List<LocalShare> _shares = [];

  bool get cameraOn => _cameraOn;

  /// The screens this client is sharing, in the order they were started.
  List<LocalShare> get shares => List.unmodifiable(_shares);

  bool get screenSharing => _shares.isNotEmpty;

  /// Turns the camera on or off.
  ///
  /// Separate from joining on purpose: a voice channel should not light the
  /// camera indicator just because someone wanted to talk.
  Future<void> setCameraEnabled(bool enabled) async {
    final participant = _room?.localParticipant;
    if (participant == null) return;
    try {
      await participant.setCameraEnabled(enabled);
      _cameraOn = enabled;
      notifyListeners();
      unawaited(_republishMembership());
    } catch (error, stack) {
      debugPrint('[voice] camera toggle failed: $error\n$stack');
      _error = l10n.couldNotSwitchCamera;
      _errorDetail = null;
      notifyListeners();
    }
  }

  /// Switches between the front and the back camera, where a phone has both.
  /// The browser picks the camera by facing mode; whether there is a second
  /// one to pick is for the caller to ask first.
  Future<void> flipCamera() async {
    final track = _room?.localParticipant
        ?.getTrackPublicationBySource(lk.TrackSource.camera)
        ?.track;
    if (track is! lk.LocalVideoTrack) return;
    // Which way the track faces now, from its own options: a camera switched
    // off and on keeps them, so nothing kept here could be trusted.
    final options = track.currentOptions;
    final back =
        options is lk.CameraCaptureOptions &&
        options.cameraPosition == lk.CameraPosition.back;
    try {
      await track.setCameraPosition(
        back ? lk.CameraPosition.front : lk.CameraPosition.back,
      );
      notifyListeners();
    } catch (error, stack) {
      debugPrint('[voice] camera flip failed: $error\n$stack');
      // The restart stopped the camera before the other one failed to
      // open. Back to the one that worked; failing that, the camera goes
      // off, so the button does not claim a picture nobody gets.
      try {
        await track.restartTrack(options);
      } catch (error) {
        debugPrint('[voice] camera back to $options failed: $error');
        await setCameraEnabled(false);
      }
      notifyListeners();
    }
  }

  /// Starts sharing the capture source [sourceId], alongside any already up.
  ///
  /// **Deliberately not `setScreenShareEnabled`.** That call resolves to
  /// `setSourceEnabled(TrackSource.screenShareVideo, …)`, which looks for an
  /// existing publication of that source first and, if it finds one, unmutes it
  /// and *discards the new source id without a word*. Sharing a second screen
  /// through it does not fail — it silently re-shares the first. Publishing the
  /// track directly is the only way to have more than one.
  ///
  /// [withSystemAudio] starts the sound beside the picture (see
  /// [LoopbackAudio]), a WASAPI loopback track on Windows; on macOS it becomes
  /// `audio: true` in the `getDisplayMedia` call. It is published as a
  /// separate `screenShareAudio` track, which is what the second per-user
  /// volume slider acts on. Windows does not always produce one — a source
  /// with nothing playing yields video alone — so its absence is normal
  /// rather than a failure.
  ///
  /// Media encryption still applies: `E2EEManager` attaches a frame cryptor
  /// from `LocalTrackPublishedEvent`, which this path fires exactly as the
  /// convenience method does.
  Future<void> startScreenShare(
    String sourceId, {
    required bool withSystemAudio,
    String name = '',
  }) async {
    final participant = _room?.localParticipant;
    if (participant == null) return;

    // Sharing one window twice would publish two identical streams, and give
    // everybody else two identical tiles.
    if (_shares.any((share) => share.sourceId == sourceId)) return;

    Completer<void>? soundTurn;
    try {
      final options = _screenCaptureOptions(sourceId: sourceId);
      final publishOptions = _screenPublishOptions;
      // Apart from the picture where it can be started again on its own.
      final ownSound = withSystemAudio && LoopbackAudio.applies;
      if (ownSound) {
        soundTurn = Completer();
        _shareSoundStarts++;
      }
      final tracks = withSystemAudio && !ownSound
          ? await lk.LocalVideoTrack.createScreenShareTracksWithAudio(options)
          : <lk.LocalTrack>[
              await lk.LocalVideoTrack.createScreenShareTrack(options),
            ];

      lk.LocalTrackPublication<lk.LocalVideoTrack>? video;
      lk.LocalTrackPublication<lk.LocalAudioTrack>? audio;

      for (final track in tracks) {
        if (track is lk.LocalVideoTrack) {
          video = await participant.publishVideoTrack(
            track,
            publishOptions: publishOptions,
          );
        } else if (track is lk.LocalAudioTrack) {
          audio = await participant.publishAudioTrack(
            track,
            publishOptions: kScreenAudioPublishOptions,
          );
        }
      }

      if (video == null) {
        // No video means there is nothing to share, whatever became of the
        // audio. Take the orphaned loopback track down with it rather than
        // leave a screen share that is audio only.
        if (audio != null) await participant.removePublishedTrack(audio.sid);
        throw StateError('screen share produced no video track');
      }

      // Hung up in the meantime.
      if (!_stillSharing(participant, video.track)) {
        await _takeDownShareTrack(participant, video.track, video.sid);
        await _takeDownShareTrack(participant, audio?.track, audio?.sid);
        return;
      }

      // [name] comes from the picker, which is the only place the window
      // title is ever visible.
      //
      // It used to be read off `track.mediaStreamTrack.label` instead, on the
      // belief that the capturer names its source. It does not on Windows —
      // flutter_webrtc's backend returns a bare track GUID, which is exactly
      // the string people were seeing in the sharing list. The note further
      // down this file, on `_participantsFor`, said as much all along.
      _shares.add(
        LocalShare(
          sourceId: sourceId,
          label: name.trim().isNotEmpty
              ? name.trim()
              : l10n.screenSharesCount(_shares.length + 1),
          videoSid: _sidNow(participant, video)!,
          audioSid: _sidNow(participant, audio),
          videoTrack: video.track,
          audioTrack: audio?.track,
        ),
      );
      _cue(CallSound.streamStart);
      notifyListeners();

      // The picture is up and can be stopped; its sound follows.
      if (soundTurn != null) {
        // One recording at a time: the newest share takes the sound over, once
        // the one before it has its own.
        final before = _shareSoundTurn;
        _shareSoundTurn = soundTurn.future;
        await before;
        await _shareSoundRefresh;
        if (_stillSharing(participant, video.track)) {
          await _dropShareSound(participant);
          await _addShareSound(participant, sourceId, video.track);
        }
      }
    } catch (error, stack) {
      debugPrint('[voice] screen share failed: $error\n$stack');
      _error = l10n.couldNotStartSharing;
      _errorDetail = null;
      notifyListeners();
    } finally {
      if (soundTurn != null) {
        soundTurn.complete();
        _shareSoundStarts--;
        // The switches may have changed while the sound was being published.
        unawaited(_refreshShareSound());
      }
    }
  }

  /// Starts a share in a browser, alongside any already up.
  ///
  /// The browser asks what to share in its own dialog; there is no source
  /// list to offer, so nothing to pass in. With [withAudio] the dialog offers
  /// the sound of a tab or the screen where the browser can (Chrome, Edge);
  /// elsewhere it shares the picture alone. Cancelling the dialog is a
  /// permission error and returns quietly. Stopping from the browser's own
  /// "Stop sharing" bar ends the track, which takes the share down here too.
  Future<void> startBrowserScreenShare({required bool withAudio}) async {
    final participant = _room?.localParticipant;
    if (participant == null) return;
    final sourceId = 'browser:${++_browserShares}';
    // The browser's dialog can stay open for as long as the user likes; the
    // call may have ended or been replaced by the time it closes.
    final generation = _joinGeneration;
    bool stale() => _disposed || generation != _joinGeneration || _room == null;
    var tracks = const <lk.LocalTrack>[];
    lk.LocalTrackPublication<lk.LocalVideoTrack>? video;
    lk.LocalTrackPublication<lk.LocalAudioTrack>? audio;
    // Set when the browser's own "Stop sharing" ends the picture. Until the
    // share is listed below there is nothing for `stopScreenShare` to find,
    // so an early stop is caught here instead.
    var ended = false;
    var listed = false;
    try {
      final options = _screenCaptureOptions();
      final publishOptions = _screenPublishOptions;
      tracks = withAudio
          ? await lk.LocalVideoTrack.createScreenShareTracksWithAudio(options)
          : <lk.LocalTrack>[
              await lk.LocalVideoTrack.createScreenShareTrack(options),
            ];
      if (stale()) throw const _StaleShare();

      for (final track in tracks) {
        if (track is lk.LocalVideoTrack) {
          track.mediaStreamTrack.onEnded = () {
            ended = true;
            if (listed) unawaited(_stopShareOf(track));
          };
          video = await participant.publishVideoTrack(
            track,
            publishOptions: publishOptions,
          );
          if (stale()) throw const _StaleShare();
        } else if (track is lk.LocalAudioTrack) {
          audio = await participant.publishAudioTrack(
            track,
            publishOptions: kScreenAudioPublishOptions,
          );
          if (stale()) throw const _StaleShare();
        }
      }
      if (video == null) {
        throw StateError('screen share produced no video track');
      }
      if (ended) throw const _StaleShare();
      listed = true;
      _shares.add(
        LocalShare(
          sourceId: sourceId,
          label: l10n.screenSharesCount(_shares.length + 1),
          videoSid: _sidNow(participant, video)!,
          audioSid: _sidNow(participant, audio),
          videoTrack: video.track,
          audioTrack: audio?.track,
        ),
      );
      _cue(CallSound.streamStart);
      notifyListeners();
    } catch (error, stack) {
      // Half a share is no share: whatever went out is taken back and the
      // capture ends, or the browser would keep its "sharing" bar up with
      // nothing in the app to stop it.
      for (final publication in [?video, ?audio]) {
        try {
          await participant.removePublishedTrack(publication.sid);
        } catch (_) {}
      }
      for (final track in tracks) {
        try {
          await track.stop();
        } catch (_) {}
      }
      // Cancelling the browser's dialog is an answer, not a failure; the
      // computer or a policy refusing is one, and is said.
      if (error is _StaleShare ||
          stale() ||
          (isMediaPermissionError(error) && !isShareBlockedError(error))) {
        return;
      }
      debugPrint('[voice] screen share failed: $error\n$stack');
      _error = l10n.couldNotStartSharing;
      _errorDetail = null;
      notifyListeners();
    }
  }

  int _browserShares = 0;

  /// Starts a share on a Linux Wayland session, alongside any already up.
  ///
  /// There is no source id to pass in: on Wayland only the desktop knows what
  /// can be shared, and the xdg-desktop-portal asks the user itself. See
  /// [WaylandScreencast]. Returns quietly when they cancel its picker.
  ///
  /// The portal's capture is published like flutter_webrtc's own, so
  /// everything [startScreenShare] says about publishing directly and about
  /// encryption holds here too. The portal shares pictures only; with
  /// [withSystemAudio] the sound of every other program is recorded beside
  /// it (see [WaylandScreencast.startAudio]) and published as the share's
  /// `screenShareAudio` track, as on Windows.
  Future<void> startWaylandScreenShare({bool withSystemAudio = false}) async {
    final participant = _room?.localParticipant;
    if (participant == null) return;

    _portalEnded ??= WaylandScreencast.ended.listen(_onPortalShareEnded);

    WaylandShare? share;
    var withAudio = false;
    try {
      // Every share's sound would be the same mix of every program, so only
      // one share carries it; a second would play everything twice. Taken
      // before the picker opens, since a second share can be started while
      // it is still open.
      withAudio =
          withSystemAudio &&
          _shareSoundStarts == 0 &&
          !_shares.any(
            (s) =>
                s.audioSid != null ||
                // Without one only until its restart is through.
                (_shareSoundRefresh != null && s.videoTrack == _soundShare),
          );
      if (withAudio) _shareSoundStarts++;
      // Read before the picker opens, so capture and encoder agree even if
      // the setting changes while it is open.
      final captureOptions = _screenCaptureOptions();
      final publishOptions = _screenPublishOptions;
      share = await WaylandScreencast.start(fps: screenShareFps.value);
      if (share == null) return;
      // The picker can stay open for as long as the user likes; the call may
      // have ended, or become a different one, in the meantime.
      if (_disposed || _room?.localParticipant != participant) {
        await WaylandScreencast.stop(share.sessionId);
        // flutter_webrtc keeps the streams until Dart lets them go.
        await _disposeQuietly(share.stream);
        return;
      }

      // The constructor LiveKit's own createScreenShareTrack uses, marked
      // internal. That factory cannot be used: it captures through
      // getDisplayMedia, which is the X11-only capturer this path replaces.
      // The stream handed in has the same shape getDisplayMedia returns.
      // ignore: invalid_use_of_internal_member
      final track = lk.LocalVideoTrack(
        lk.TrackSource.screenShareVideo,
        share.stream,
        share.stream.getVideoTracks().first,
        captureOptions.copyWith(sourceId: share.sessionId),
      );
      final video = await participant.publishVideoTrack(
        track,
        publishOptions: publishOptions,
      );

      // Hung up in the meantime.
      if (!_stillSharing(participant, video.track)) {
        await _takeDownShareTrack(participant, video.track, video.sid);
        await WaylandScreencast.stop(share.sessionId);
        return;
      }

      // The portal does not say what was picked, so there is no window title
      // to show, only a number.
      _shares.add(
        LocalShare(
          sourceId: share.sessionId,
          label: l10n.screenSharesCount(_shares.length + 1),
          videoSid: _sidNow(participant, video)!,
          audioSid: null,
          videoTrack: video.track,
        ),
      );
      _cue(CallSound.streamStart);
      notifyListeners();

      // Ended by the desktop while it was being published, before it was in
      // the list to be found: take it down now.
      if (_portalEndedEarly.remove(share.sessionId)) {
        await stopScreenShare(_sidNow(participant, video)!);
      }

      if (withAudio && _stillSharing(participant, video.track)) {
        await _addShareSound(participant, share.sessionId, video.track);
      }
    } catch (error, stack) {
      debugPrint('[voice] Wayland screen share failed: $error\n$stack');
      final started = share;
      if (started != null) {
        await WaylandScreencast.stop(started.sessionId);
      }
      _error = l10n.couldNotStartSharing;
      _errorDetail = null;
      notifyListeners();
    } finally {
      // Once published, the share's audioSid says so; if it was not, the
      // sound is free for the next share.
      if (withAudio) _shareSoundStarts--;
      final started = share;
      if (started != null) _portalEndedEarly.remove(started.sessionId);
      // The switches may have changed while the sound was being published.
      if (withAudio) unawaited(_refreshShareSound());
    }
  }

  /// How the microphone was processed when the sound of a share was last
  /// started.
  lk.AudioCaptureOptions? _shareSoundProcessing;

  /// Starts the sound of the share [sourceId] and publishes it.
  ///
  /// Null when it could not be: the picture is up already, and a share without
  /// sound beats none. Its recording stops, so the next share may take the
  /// sound.
  Future<lk.LocalTrackPublication<lk.LocalAudioTrack>?> _publishShareSound(
    lk.LocalParticipant participant,
    String sourceId,
    lk.LocalVideoTrack? video,
  ) async {
    lk.LocalAudioTrack? sound;
    try {
      // A recording started for a call that is over would stop the one of the
      // call after it.
      if (_disposed || _room?.localParticipant != participant) return null;
      final processing = _currentMicProcessing(participant);
      final start = WaylandScreencast.isPortalSource(sourceId)
          ? WaylandScreencast.startAudio
          : LoopbackAudio.start;
      final stream = await start(
        sourceId,
        echoCancellation: processing.echoCancellation,
        noiseSuppression: processing.noiseSuppression,
        autoGainControl: processing.autoGainControl,
        highPassFilter: processing.highPassFilter,
      );
      if (stream == null) return null;
      // LiveKit owns the stream now, and disposes it itself if the publish
      // fails.
      // ignore: invalid_use_of_internal_member
      sound = lk.LocalAudioTrack(
        lk.TrackSource.screenShareAudio,
        stream,
        stream.getAudioTracks().first,
        const lk.AudioCaptureOptions(),
      );
      // Starting takes a while. Nothing is sent for a share that is over.
      if (!_stillSharing(participant, video)) {
        await _discardShareSound(participant, sourceId, sound);
        await _disposeQuietly(stream);
        return null;
      }
      final published = await participant.publishAudioTrack(
        sound,
        publishOptions: kScreenAudioPublishOptions,
      );
      _soundShare = video;
      _shareSound = sound;
      _shareSoundProcessing = processing;
      return published;
    } catch (error, stack) {
      debugPrint('[voice] share audio failed: $error\n$stack');
      await _discardShareSound(participant, sourceId, sound);
      return null;
    }
  }

  /// Gives the running share with the picture [video] its sound.
  Future<void> _addShareSound(
    lk.LocalParticipant participant,
    String sourceId,
    lk.LocalVideoTrack? video,
  ) async {
    final sound = await _publishShareSound(participant, sourceId, video);
    if (!_setShareAudio(video, sound)) {
      // Stopped in the meantime, and it did not know of this sound.
      await _discardShareSound(participant, sourceId, sound?.track);
    } else if (sound == null &&
        !_shares.any((s) => s.videoTrack == _soundShare)) {
      // No other share to give the sound back to, so this one gets the next
      // chance.
      _soundShare = video;
    }
  }

  /// Takes down a sound that failed, or that came up after its picture went.
  Future<void> _discardShareSound(
    lk.LocalParticipant participant,
    String sourceId,
    lk.LocalAudioTrack? sound,
  ) async {
    try {
      if (WaylandScreencast.isPortalSource(sourceId)) {
        await WaylandScreencast.stopAudio(sourceId);
      } else if (sound != null) {
        await LoopbackAudio.stop(sound.mediaStreamTrack.id!);
      }
    } catch (error, stack) {
      debugPrint('[voice] dropping share audio failed: $error\n$stack');
    }
    await _takeDownShareTrack(participant, sound, null);
  }

  /// Whether [video] is still being sent: the call may have ended, or the
  /// picture stopped, before its sound was started. Not read off the
  /// publications, which are empty for a while in a full reconnect.
  bool _stillSharing(lk.LocalParticipant participant, lk.LocalTrack? video) =>
      !_disposed &&
      _room?.localParticipant == participant &&
      !_endedShareTracks.contains(video);

  /// Tracks of shares that ended in this call. LiveKit may be about to publish
  /// one again after a reconnect; it is then taken down at once.
  final Set<lk.LocalTrack> _endedShareTracks = {};

  /// Stops sending [track], whatever its sid is by now. [sid] is for a track
  /// that is not known.
  Future<void> _takeDownShareTrack(
    lk.LocalParticipant participant,
    lk.LocalTrack? track,
    String? sid,
  ) async {
    if (track != null) _endedShareTracks.add(track);
    try {
      final now = track == null
          ? sid
          : participant.trackPublications.values
                .where((p) => p.track == track)
                .firstOrNull
                ?.sid;
      if (now != null) {
        await participant.removePublishedTrack(now);
      } else {
        // Between two publications, or the call is over.
        await track?.stop();
      }
    } catch (error, stack) {
      debugPrint('[voice] taking down a share failed: $error\n$stack');
    }
  }

  /// The sid of [publication]'s track by now.
  String? _sidNow(
    lk.LocalParticipant participant,
    lk.LocalTrackPublication? publication,
  ) =>
      participant.trackPublications.values
          .where((p) => p.track != null && p.track == publication?.track)
          .firstOrNull
          ?.sid ??
      publication?.sid;

  /// Follows a share's track that a full reconnect published again.
  void _onShareTrackPublished(lk.LocalTrackPublishedEvent event) {
    final track = event.publication.track;
    if (track == null) return;
    if (_endedShareTracks.contains(track)) {
      unawaited(_takeDownShareTrack(event.participant, track, null));
      return;
    }
    final sid = event.publication.sid;
    for (var i = 0; i < _shares.length; i++) {
      final share = _shares[i];
      if (share.videoTrack == track) _shares[i] = share.withVideoSid(sid);
      if (share.audioTrack == track) {
        _shares[i] = share.withAudio(sid, share.audioTrack);
      }
    }
  }

  /// The share's sound as it is published now. A reconnect gives it another
  /// sid, so it is looked up by its track.
  lk.LocalTrackPublication<lk.LocalAudioTrack>? _soundPublication(
    lk.LocalParticipant participant,
  ) => participant.audioTrackPublications
      .where((p) => p.track != null && p.track == _shareSound)
      .firstOrNull;

  /// Notes the sound of the share with the picture [video]. False when the
  /// share is gone.
  bool _setShareAudio(
    lk.LocalVideoTrack? video,
    lk.LocalTrackPublication<lk.LocalAudioTrack>? sound,
  ) {
    final index = _shares.indexWhere((s) => s.videoTrack == video);
    if (index < 0) return false;
    _shares[index] = _shares[index].withAudio(sound?.sid, sound?.track);
    _safeNotify();
    return true;
  }

  /// Takes the sound off the share that carries it, for another to take over.
  /// Should that one fail, [_refreshShareSound] gives it back.
  Future<void> _dropShareSound(lk.LocalParticipant participant) async {
    final share = _soundShare;
    if (share == null || !_shares.any((s) => s.videoTrack == share)) return;
    await _takeDownShareTrack(participant, _shareSound, null);
    _setShareAudio(share, null);
  }

  /// What the microphone runs with, or will once it is opened.
  lk.AudioCaptureOptions _currentMicProcessing(lk.LocalParticipant me) {
    final track = me
        .getTrackPublicationBySource(lk.TrackSource.microphone)
        ?.track;
    return track is lk.LocalAudioTrack
        ? track.currentOptions
        : _micProcessing();
  }

  /// Starts the sound of a running share again when the microphone's
  /// processing has changed since.
  ///
  /// The sound carries the microphone's switches (see
  /// [WaylandScreencast.startAudio]) and WebRTC applies them again whenever
  /// the connection is renegotiated, so an old set would come back over the
  /// new one.
  Future<void> _refreshShareSound() {
    final running = _shareSoundRefresh;
    if (running != null) {
      _shareSoundRetry = true;
      return running;
    }
    return _shareSoundRefresh = _restartShareSound().whenComplete(
      () => _shareSoundRefresh = null,
    );
  }

  Future<void> _restartShareSound() async {
    // Not before the caller has noted that this runs.
    await null;
    do {
      _shareSoundRetry = false;
      // Asked again once that share is up, or was cancelled.
      if (_shareSoundStarts > 0) return;
      final room = _room;
      final participant = room?.localParticipant;
      final index = _soundShare == null
          ? -1
          : _shares.indexWhere((s) => s.videoTrack == _soundShare);
      if (_disposed || participant == null || index < 0) return;
      // Left to [lk.RoomReconnectedEvent].
      if (_roomRestarting ||
          room?.connectionState != lk.ConnectionState.connected) {
        return;
      }
      final share = _shares[index];
      final used = _shareSoundProcessing;
      if (share.audioSid != null &&
          used != null &&
          sameMicProcessing(used, _currentMicProcessing(participant))) {
        continue;
      }

      try {
        final old = _soundPublication(participant);
        // Missing while LiveKit publishes it again after a reconnect, and then
        // left to [lk.RoomReconnectedEvent] too.
        if (old == null && share.audioSid != null) return;
        if (old != null) {
          await _takeDownShareTrack(participant, _shareSound, null);
        }
        // Not once another share has begun to take it.
        final sound = _shareSoundStarts > 0
            ? null
            : await _publishShareSound(
                participant,
                share.sourceId,
                share.videoTrack,
              );
        if (!_setShareAudio(share.videoTrack, sound)) {
          // Stopped in the meantime, and it did not know of this sound.
          await _discardShareSound(participant, share.sourceId, sound?.track);
        } else if (sound != null) {
          // The switches may have changed again meanwhile.
          _shareSoundRetry = true;
          _shareSoundFailures = 0;
        } else {
          _retryShareSoundLater();
        }
      } catch (error, stack) {
        debugPrint('[voice] restarting share audio failed: $error\n$stack');
      }
    } while (_shareSoundRetry);
  }

  /// The share that carries sound, by its picture: a screen shared again has
  /// the same source id. Still set when the sound could not be started again,
  /// so that the next chance is taken.
  lk.LocalVideoTrack? _soundShare;

  /// Its sound, as last published.
  lk.LocalAudioTrack? _shareSound;

  /// The sound of a running share being started again, while it is.
  Future<void>? _shareSoundRefresh;

  /// Whether LiveKit is setting the connection up anew and has not begun to
  /// publish our tracks again. The connection state says connected before
  /// that. The first track published ends it, not only
  /// [lk.RoomReconnectedEvent], which never comes when one track fails; from
  /// then on a sound still to be published is missing from the publications.
  bool _roomRestarting = false;

  /// Tries a sound that could not be started again a few times more: Windows
  /// may be without an output for a moment. After that, a reconnect or change
  /// of the switches does.
  void _retryShareSoundLater() {
    const waits = [1, 3, 10];
    _shareSoundTimer?.cancel();
    if (_disposed || _shareSoundFailures >= waits.length) {
      _shareSoundFailures = 0;
      return;
    }
    _shareSoundTimer = Timer(
      Duration(seconds: waits[_shareSoundFailures++]),
      () => unawaited(_refreshShareSound()),
    );
  }

  Timer? _shareSoundTimer;
  int _shareSoundFailures = 0;

  /// Whether another restart was asked for while one was under way.
  bool _shareSoundRetry = false;

  /// Portal shares that ended before they were in [_shares].
  final Set<String> _portalEndedEarly = {};

  static Future<void> _disposeQuietly(rtc.MediaStream? stream) async {
    if (stream == null) return;
    try {
      await stream.dispose();
    } catch (error) {
      debugPrint('[voice] disposing a share stream failed: $error');
    }
  }

  /// How many shares that will carry sound are being started.
  int _shareSoundStarts = 0;

  /// Done when the last of them has its sound, for the next one to begin.
  Future<void> _shareSoundTurn = Future.value();

  /// Portal shares that ended outside the app: the desktop's own "stop
  /// sharing" control, or the window being shared closing.
  StreamSubscription<String>? _portalEnded;

  void _onPortalShareEnded(String sessionId) {
    // A copy: stopScreenShare takes the share out of the list.
    final ended = _shares.where((s) => s.sourceId == sessionId).toList();
    // Not in the list yet: still being published. It is taken down once
    // it is (see startWaylandScreenShare).
    if (ended.isEmpty) _portalEndedEarly.add(sessionId);
    for (final share in ended) {
      unawaited(stopScreenShare(share.videoSid));
    }
  }

  /// Stops one share, leaving any others running.
  ///
  /// Removed from the list before the unpublish rather than after: the far end
  /// stops seeing the tile the moment the track goes, and a control that waits
  /// for a round trip before admitting it worked reads as broken.
  Future<void> stopScreenShare(String videoSid) async {
    final participant = _room?.localParticipant;
    if (participant == null) return;

    final index = _shares.indexWhere((share) => share.videoSid == videoSid);
    if (index < 0) return;
    final share = _shares.removeAt(index);
    _cue(CallSound.streamStop);
    notifyListeners();

    try {
      await _takeDownShareTrack(participant, share.videoTrack, share.videoSid);
      // Taken down separately, because it was published separately — which is
      // the whole reason more than one share is possible. The convenience
      // method's paired teardown only applies to the pair it created itself.
      if (share.audioSid != null) {
        await _takeDownShareTrack(
          participant,
          share.audioTrack,
          share.audioSid,
        );
      }
    } finally {
      await WaylandScreencast.stop(share.sourceId);
    }
  }

  /// Stops the share with the picture [track], whatever its sid is by now.
  Future<void> _stopShareOf(lk.LocalVideoTrack? track) async {
    if (track == null) return;
    for (final share in _shares.where((s) => s.videoTrack == track).toList()) {
      await stopScreenShare(share.videoSid);
    }
  }

  /// Stops every share at once.
  Future<void> stopAllScreenShares() async {
    // By track: a reconnect in between gives the rest other sids.
    for (final track in [for (final share in _shares) share.videoTrack]) {
      await _stopShareOf(track);
    }
  }

  /// Everybody in this call, one entry per connected device.
  ///
  /// Recomputed on read rather than cached: it changes only when LiveKit fires
  /// a track or participant event, and those already trigger a notify, so
  /// caching would add a second source of truth for no gain. It compares by
  /// value, so a notify that changed nothing costs a comparison and no repaint.
  ///
  /// Remote participants come first in identity order, and we come last.
  /// Identity order rather than the map's own is what stops tiles reshuffling
  /// when somebody unrelated reconnects; putting ourselves last stops our own
  /// tile jumping around as other people come and go.
  // ---------------------------------------------------------------------------
  // What this computer receives
  // ---------------------------------------------------------------------------

  /// Streams somebody chose to see or not to see, by [streamKey]. What is not
  /// in here follows [setVideoPolicy].
  final Map<String, bool> _streamShown = {};
  final Map<String, ReceiveLimit> _personLimit = {};
  final Map<String, ReceiveFps> _personFps = {};
  ReceiveLimit _defaultLimit = ReceiveLimit.none;
  ReceiveFps _defaultFps = ReceiveFps.none;
  bool _showCameras = true;
  bool _showScreens = true;

  /// My screen shares also go out at lower qualities. Read when a share
  /// starts; a running share keeps what it started with.
  bool sendScreenLayers = true;

  /// How many frames a second a screen share is captured and sent with. Read
  /// when a share starts, like [sendScreenLayers].
  ScreenShareFps screenShareFps = ScreenShareFps.fps30;

  lk.ScreenShareCaptureOptions _screenCaptureOptions({String? sourceId}) =>
      screenCaptureOptions(screenShareFps, sourceId: sourceId);

  lk.VideoPublishOptions get _screenPublishOptions =>
      screenPublishOptions(screenShareFps, layers: sendScreenLayers).copyWith(
        // LiveKit turns it off in an encrypted call, but only in the room's
        // own options, which these take the place of.
        backupVideoCodec:
            _room?.roomOptions.defaultVideoPublishOptions.backupVideoCodec,
      );

  /// Whether [userId] shares a screen in one quality only, so a receive
  /// limit cannot pick a smaller one. LiveKit reports this for every client,
  /// not only Hardline.
  bool sendsOneScreenQuality(String userId) {
    final room = _room;
    if (room == null) return false;
    for (final participant in room.remoteParticipants.values) {
      if (matrixUserIdOf(participant.identity) != userId) continue;
      for (final publication in participant.trackPublications.values) {
        if (publication.source == lk.TrackSource.screenShareVideo &&
            !publication.simulcasted) {
          return true;
        }
      }
    }
    return false;
  }

  static String streamKey(String userId, {required bool screen}) =>
      '$userId|${screen ? 'screen' : 'camera'}';

  /// Whether [userId]'s camera or screen is hidden for this computer only.
  ///
  /// Hidden means not subscribed: the SFU stops sending it, so it costs
  /// nothing.
  bool isStreamHidden(String userId, {required bool screen}) =>
      !(_streamShown[streamKey(userId, screen: screen)] ??
          (screen ? _showScreens : _showCameras));

  void setStreamHidden(
    String userId, {
    required bool screen,
    required bool hidden,
  }) {
    _streamShown[streamKey(userId, screen: screen)] = !hidden;
    _applyVideoPolicy();
    _safeNotify();
  }

  /// The most this computer asks for from [userId]'s video.
  ReceiveLimit receiveLimitFor(String userId) =>
      _personLimit[userId] ?? _defaultLimit;

  /// A limit set for [userId] alone, if any.
  ReceiveLimit? personalReceiveLimit(String userId) => _personLimit[userId];

  void setReceiveLimit(String userId, ReceiveLimit? limit) {
    if (limit == null) {
      _personLimit.remove(userId);
    } else {
      _personLimit[userId] = limit;
    }
    _applyVideoPolicy();
    _safeNotify();
  }

  /// The most frames a second this computer asks for from [userId]'s video.
  ReceiveFps receiveFpsFor(String userId) => _personFps[userId] ?? _defaultFps;

  /// A frame rate set for [userId] alone, if any.
  ReceiveFps? personalReceiveFps(String userId) => _personFps[userId];

  void setReceiveFps(String userId, ReceiveFps fps) {
    _personFps[userId] = fps;
    _applyVideoPolicy();
    _safeNotify();
  }

  /// The most [feed] takes under the limits for [userId], in kbit/s. Null when
  /// its sender does not say.
  int? expectedKbpsOf(CallVideoFeed feed, String userId) {
    // LiveKit keeps what the sender announced to itself, and nothing else has
    // it.
    // ignore: invalid_use_of_internal_member
    final info = _publicationOf(feed)?.latestInfo;
    if (info == null) return null;
    var layers = info.codecs.isEmpty ? null : info.codecs.first.layers;
    // Older servers fill only the list for the whole track.
    // ignore: deprecated_member_use
    if (layers == null || layers.isEmpty) layers = info.layers;
    return expectedKbps(
      [
        for (final layer in layers)
          (height: layer.height, kbps: layer.bitrate ~/ 1000),
      ],
      receiveLimitFor(userId),
      receiveFpsFor(userId),
    );
  }

  /// What [feed] takes right now, in kbit/s. LiveKit measures it every two
  /// seconds; null until it has.
  num? receivedKbpsOf(CallVideoFeed feed) {
    final track = feed.track;
    if (track is! lk.RemoteVideoTrack) return null;
    // Not in bit/s, as its name suggests: the stats' timestamps make it kbit/s.
    return track.currentBitrate;
  }

  lk.RemoteTrackPublication? _publicationOf(CallVideoFeed feed) {
    for (final participant
        in _room?.remoteParticipants.values ?? const <lk.RemoteParticipant>[]) {
      for (final publication in participant.trackPublications.values) {
        if (identical(publication.track, feed.track)) return publication;
      }
    }
    return null;
  }

  /// The defaults from the settings.
  void setVideoPolicy({
    required ReceiveLimit limit,
    required ReceiveFps fps,
    required bool showCameras,
    required bool showScreens,
  }) {
    if (limit == _defaultLimit &&
        fps == _defaultFps &&
        showCameras == _showCameras &&
        showScreens == _showScreens) {
      return;
    }
    _defaultLimit = limit;
    _defaultFps = fps;
    _showCameras = showCameras;
    _showScreens = showScreens;
    _applyVideoPolicy();
    _safeNotify();
  }

  /// Remote video that is there but hidden for this computer, for the
  /// placeholder tiles.
  List<HiddenStream> get hiddenStreams {
    final room = _room;
    if (room == null) return const [];
    final hidden = <HiddenStream>[];
    for (final participant in room.remoteParticipants.values) {
      final userId = matrixUserIdOf(participant.identity);
      for (final publication in participant.trackPublications.values) {
        if (publication.kind != lk.TrackType.VIDEO || publication.muted) {
          continue;
        }
        final screen = publication.source == lk.TrackSource.screenShareVideo;
        if (!isStreamHidden(userId, screen: screen)) continue;
        hidden.add(
          HiddenStream(
            userId: userId,
            identity: participant.identity,
            screen: screen,
          ),
        );
      }
    }
    return hidden;
  }

  void _applyVideoPolicy() {
    final room = _room;
    if (room == null || _disposed) return;
    for (final participant in room.remoteParticipants.values) {
      final userId = matrixUserIdOf(participant.identity);
      for (final publication in participant.trackPublications.values) {
        if (publication.kind != lk.TrackType.VIDEO) continue;
        final screen = publication.source == lk.TrackSource.screenShareVideo;
        if (isStreamHidden(userId, screen: screen)) {
          if (publication.subscribed) unawaited(publication.unsubscribe());
          continue;
        }
        if (!publication.subscribed) unawaited(publication.subscribe());
        final dimensions = switch (receiveLimitFor(userId)) {
          ReceiveLimit.none => null,
          ReceiveLimit.p1080 => const lk.VideoDimensions(1920, 1080),
          ReceiveLimit.p720 => const lk.VideoDimensions(1280, 720),
          ReceiveLimit.p360 => const lk.VideoDimensions(640, 360),
        };
        unawaited(
          dimensions == null
              ? publication.setVideoQuality(lk.VideoQuality.HIGH)
              : publication.setVideoDimensions(dimensions),
        );
        final fps = fpsToRequest(
          receiveFpsFor(userId),
          requested: publication.fps,
        );
        if (fps != null) unawaited(publication.setVideoFPS(fps));
      }
    }
  }

  List<LiveParticipant> get participants {
    final room = _room;
    if (room == null) return const [];

    final matrixRoom = _roomId == null ? null : client.getRoomById(_roomId!);

    // Deafening never reaches LiveKit — it is a property of somebody's own
    // playback — so it is read from the call-membership state events instead,
    // which is where this client publishes it. Built once per read rather than
    // per participant: `liveMembershipsOf` walks the room's whole state map.
    final deafenedDevices = <String>{
      for (final membership
          in matrixRoom == null
              ? const <MatrixRtcMembership>[]
              : liveMembershipsOf(matrixRoom))
        if (membership.deafened) '${membership.userId}|${membership.deviceId}',
    };

    LiveParticipant describe(
      lk.Participant participant, {
      required bool isLocal,
    }) {
      final userId = matrixUserIdOf(participant.identity);
      final feeds = <CallVideoFeed>[];
      var micMuted = true;

      for (final publication in participant.trackPublications.values) {
        if (publication.kind == lk.TrackType.AUDIO) {
          // Their own mute, which room state cannot carry but the SFU can. Only
          // the microphone counts: a muted screen-share audio track says
          // nothing about whether the person is talking.
          if (publication.source == lk.TrackSource.microphone) {
            micMuted = publication.muted;
          }
          continue;
        }
        if (publication.kind != lk.TrackType.VIDEO) continue;

        final track = publication.track;
        // Null until subscribed. Drawing a publication we have no track for
        // would be an empty rectangle claiming to be somebody's camera.
        if (track is! lk.VideoTrack) continue;
        // A muted camera still has a publication; drawing it would show a
        // frozen last frame rather than nothing.
        if (publication.muted) continue;

        feeds.add(
          CallVideoFeed(
            key: '${participant.identity}|${publication.sid}',
            track: track,
            isScreenShare:
                publication.source == lk.TrackSource.screenShareVideo,
            isLocal: isLocal,
          ),
        );
      }

      // The Matrix room member is the same source the sidebar reads, and using
      // it here is what makes the two agree.
      //
      // The name used to come from `participant.name`, which arrives inside
      // the SFU token — so the grid showed whatever the far end put in its JWT
      // while the sidebar showed the room's display name. For one person that
      // is "mein1337" against "Mein Dev", and since the fallback avatar is
      // drawn from initials, the same person appeared as ME on one surface and
      // MD on the other. The avatar below was already read from Matrix, so the
      // member was in hand the whole time.
      //
      // LiveKit's name is kept as the fallback for somebody the room has never
      // loaded, and still goes through `displaySafeName`: it is supplied by
      // the far end, and a name carrying a bidi override could otherwise
      // redraw itself as somebody else's on a video tile.
      final member = matrixRoom?.unsafeGetUserFromMemoryOrFallback(userId);
      final matrixName = member?.calcDisplayname() ?? '';
      final claimed = matrixName.isNotEmpty
          ? displaySafeName(matrixName, fallback: userId)
          : displaySafeName(participant.name, fallback: userId);

      return LiveParticipant(
        userId: userId,
        identity: participant.identity,
        deviceId: matrixDeviceIdOf(participant.identity),
        displayName: claimed,
        // From the Matrix room member, not from LiveKit, which has no notion
        // of an avatar. Absent for somebody the room has never loaded, which
        // the avatar widget renders as initials.
        avatarMxc: member?.avatarUrl?.toString(),
        isLocal: isLocal,
        deafened: deafenedDevices.contains(
          '$userId|${matrixDeviceIdOf(participant.identity)}',
        ),
        micMuted: micMuted,
        feeds: feeds,
      );
    }

    final remotes = room.remoteParticipants.values.toList()
      ..sort((a, b) => a.identity.compareTo(b.identity));

    return [
      for (final participant in remotes) describe(participant, isLocal: false),
      if (room.localParticipant != null)
        describe(room.localParticipant!, isLocal: true),
    ];
  }

  /// Whether [userId] is sharing a screen in the call we are connected to.
  ///
  /// Screen sharing is a LiveKit track publication, not part of the MatrixRTC
  /// membership event, so this is only answerable from inside the call. That is
  /// why `VoiceParticipant` — which describes calls we have *not* joined —
  /// cannot carry it, and why the sidebar badge has to ask here instead.
  ///
  /// Walks the publications directly rather than going through [participants]:
  /// every row in the sidebar asks this on every LiveKit event, and building a
  /// dozen participant lists to answer a dozen booleans is a lot of work to
  /// throw away.
  bool isScreenSharing(String userId) {
    final room = _room;
    if (room == null) return false;

    bool sharing(lk.Participant participant) {
      if (matrixUserIdOf(participant.identity) != userId) return false;
      return participant.trackPublications.values.any(
        (publication) =>
            publication.source == lk.TrackSource.screenShareVideo &&
            !publication.muted,
      );
    }

    final local = room.localParticipant;
    if (local != null && sharing(local)) return true;
    return room.remoteParticipants.values.any(sharing);
  }

  /// Whether [userId]'s microphone is off in the call we are connected to, on
  /// every device they are in it with. Null when they are not in it.
  ///
  /// Walks the publications directly, for the reason [isScreenSharing] does.
  bool? isMicMuted(String userId) {
    final room = _room;
    if (room == null) return null;
    bool? muted;
    for (final participant in <lk.Participant>[
      ?room.localParticipant,
      ...room.remoteParticipants.values,
    ]) {
      if (matrixUserIdOf(participant.identity) != userId) continue;
      final audible = participant.trackPublications.values.any(
        (publication) =>
            publication.source == lk.TrackSource.microphone &&
            !publication.muted,
      );
      if (audible) return false;
      muted = true;
    }
    return muted;
  }

  /// Whether [userId] is currently sharing screen audio.
  ///
  /// Used to disable the screen-share volume slider rather than offer a control
  /// that silently does nothing.
  bool hasScreenAudio(String userId) {
    final room = _room;
    if (room == null) return false;
    for (final participant in room.remoteParticipants.values) {
      if (matrixUserIdOf(participant.identity) != userId) continue;
      for (final publication in participant.trackPublications.values) {
        if (publication.source == lk.TrackSource.screenShareAudio &&
            publication.track != null) {
          return true;
        }
      }
    }
    return false;
  }

  /// Called when the stored preferences changed.
  void onPrefsChanged() => unawaited(_reapplyAudioState());

  /// The **only** place remote audio tracks are touched.
  ///
  /// Deafen, a per-user local mute and a per-user volume are three independent
  /// inputs competing for one track. Applying them as three separate imperative
  /// operations produces ordering bugs that are miserable to track down —
  /// undeafening un-mutes someone the user had deliberately silenced, moving a
  /// slider quietly un-deafens one person, and so on.
  ///
  /// So no code path sets `enabled` or a volume directly. Everything changes an
  /// input and calls this, which recomputes the effective state from all three
  /// at once. Undeafening therefore does not "restore" anything: it flips one
  /// input and recomputes, and a locally muted user correctly stays silent.
  ///
  /// Calls are coalesced rather than queued. A continuous volume slider emits
  /// changes far faster than a round trip to the native audio backend, so
  /// running one pass per change would build an ever-growing backlog and leave
  /// the audio lagging seconds behind the thumb. Instead a pass in flight sets
  /// a dirty flag, and exactly one more pass runs afterwards with the final
  /// values — which is all anyone can hear anyway.
  Future<void> _reapplyAudioState() async {
    if (_reapplyInFlight) {
      _reapplyDirty = true;
      return;
    }
    _reapplyInFlight = true;
    try {
      do {
        _reapplyDirty = false;
        await _applyAudioOnce();
      } while (_reapplyDirty && !_disposed);
    } finally {
      _reapplyInFlight = false;
    }
  }

  /// How loud a remote track plays: what was set for that person's device,
  /// with the app's volume on top.
  double _playbackVolume(
    VoicePrefsState prefs,
    String identity, {
    required bool screen,
  }) {
    final audio = prefs.audioFor(
      matrixUserIdOf(identity),
      matrixDeviceIdOf(identity),
    );
    return prefs.playbackVolume(
      screen ? audio.screenVolume : audio.micVolume,
      max: kIsWeb ? 1 : kMaxVolume,
    );
  }

  Future<void> _applyAudioOnce() async {
    final room = _room;
    if (room == null) return;
    final prefs = readPrefs();

    for (final participant in room.remoteParticipants.values) {
      final userId = matrixUserIdOf(participant.identity);
      final deviceId = matrixDeviceIdOf(participant.identity);

      // Muting follows the person — it says "I do not want to hear this human",
      // which stays true when they switch machines. Volume follows the device,
      // because the same person is quiet from a laptop and loud from a desk
      // mic. A device not seen before starts at the volume last chosen for
      // the person.
      final silenced = _deafened || prefs.forUser(userId).locallyMuted;

      for (final publication in participant.trackPublications.values) {
        if (publication.kind != lk.TrackType.AUDIO) continue;
        final track = publication.track;
        if (track == null) continue;

        final isScreenAudio =
            publication.source == lk.TrackSource.screenShareAudio;
        final volume = _playbackVolume(
          prefs,
          participant.identity,
          screen: isScreenAudio,
        );
        final mediaTrack = track.mediaStreamTrack;

        try {
          // `enabled = false` rather than a zero volume: it is synchronous,
          // unambiguous, and leaves the stored gain intact so unmuting restores
          // the level the user had chosen instead of resetting it.
          mediaTrack.enabled = !silenced;
          if (kIsWeb) {
            // No native gain in a browser: the track plays through an audio
            // element of livekit's, whose volume stops at 1. The output
            // device is chosen per element too.
            setBrowserAudioVolume(track.getCid(), volume);
            // Empty is the system default: set too, so a switch back to
            // it moves elements that had a device of their own.
            if (track is lk.RemoteAudioTrack && browserCanChooseAudioOutput()) {
              track.setSinkId(_browserOutput ?? '');
            }
          } else if (!silenced) {
            // Linear gain where 1.0 is unchanged. The clamp is not paranoia: a
            // public flutter_webrtc report of "distortion on Windows" was
            // someone passing 80 where 0.8 was meant.
            await rtc.Helper.setVolume(
              volume.clamp(0.0, kMaxVolume),
              mediaTrack,
            );
          }
        } catch (error) {
          // The desktop backend looks tracks up by id and errors with
          // "Unable to find provided track" when it cannot; that surfaces here
          // rather than anywhere the user would see it, so it is called out
          // explicitly instead of being swallowed as a generic failure.
          debugPrint(
            '[voice] FAILED to apply volume for $userId/$deviceId: $error',
          );
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Matrix side
  // ---------------------------------------------------------------------------

  /// Picks the SFU to use.
  ///
  /// Prefers whatever a live participant already advertises, so we join the
  /// call rather than starting a parallel one. Only when the room offers
  /// nothing usable do we fall back to our own homeserver's well-known service.
  ///
  /// Every candidate goes through [chooseFocus] first. These URLs come out of
  /// state events written by other people in the room, and joining sends the
  /// chosen host an OpenID token for our account — see `focus_policy.dart` for
  /// what is enforced and what remains the user's exposure.
  LiveKitFocus? _resolveFocus(Room room) {
    final advertised = [
      for (final membership in liveMembershipsOf(room))
        ...membership.focusPreferred,
    ];

    final chosen = chooseFocus(
      advertised: advertised,
      homeserverOrigin: client.homeserver?.origin,
      fallback: _fallbackFocus(room.id),
    );

    if (chosen == null && advertised.isNotEmpty) {
      debugPrint(
        '[voice] every focus advertised in ${room.id} was rejected; '
        'an SFU must be reachable over https. Advertised: '
        '${advertised.map((f) => f.serviceUrl).join(", ")}',
      );
    }
    return chosen;
  }

  /// Best-effort default when nobody is in the call yet.
  ///
  /// Derives the conventional Element Call service path from the homeserver
  /// URL. This is a guess by design — if it is wrong the token request fails
  /// with a clear error rather than connecting somewhere useless.
  LiveKitFocus? _fallbackFocus(String roomId) {
    final base = client.homeserver;
    if (base == null) return null;
    return LiveKitFocus(
      serviceUrl: '${base.origin}/livekit-jwt-service',
      alias: roomId,
    );
  }

  /// Returns the membership's event id, which the ring references.
  Future<String> _publishMembership(Room room, LiveKitFocus focus) =>
      _membershipWrites.run(room.id, () => _sendMembership(room, focus));

  final _membershipWrites = OrderedWrites();

  /// When our membership of this call was first published. Set by every join,
  /// before anything is sent.
  DateTime _memberSince = DateTime.now();

  Future<String> _sendMembership(Room room, LiveKitFocus focus) async {
    final userId = client.userID!;
    final deviceId = client.deviceID!;

    final content = {
      'application': kCallApplication,
      'call_id': '',
      'scope': 'm.room',
      'device_id': deviceId,
      'membershipID': '$userId:$deviceId',
      ...membershipTimes(since: _memberSince, now: DateTime.now()),
      'm.call.intent': 'audio',
      // Not in the MSC; see `kDeafenedKey`. Always written, so clearing it
      // is a republish rather than a delete.
      kDeafenedKey: _deafened,
      kMutedKey: _muteAnnouncer.sending(),
      kStreamsKey: [if (_cameraOn) 'camera', if (_shares.isNotEmpty) 'screen'],
      'foci_preferred': [focus.toJson()],
      'focus_active': {
        'type': 'livekit',
        'focus_selection': 'oldest_membership',
      },
    };
    try {
      final eventId = await client.setRoomStateWithKey(
        room.id,
        kCallMemberEventType,
        MatrixRtcMembership.stateKeyFor(userId: userId, deviceId: deviceId),
        content,
      );
      _muteAnnouncer.succeeded();
      return eventId;
    } catch (error) {
      // Only for the call still going. Once disposed nobody would withdraw
      // what a retry publishes, and we would stay listed for hours.
      if (!_disposed && isInCall) {
        _muteAnnouncer.failed(
          forGood:
              error is MatrixException &&
              error.error == MatrixError.M_FORBIDDEN,
          pause: switch (error) {
            MatrixException(error: MatrixError.M_LIMIT_EXCEEDED) => Duration(
              milliseconds: error.retryAfterMs ?? 10000,
            ),
            _ => null,
          },
        );
      }
      rethrow;
    }
  }

  /// Rings everyone else in the room.
  ///
  /// A timeline event, not state: it says "a call is starting, now", and it is
  /// what produces the unread badge and the "X started a call" row. Element
  /// sends one; this client did not, which is why a call started from Hardline
  /// arrived on everybody else's screen as silence, and left a timeline that
  /// said nothing had happened.
  ///
  /// Rings audibly only in a direct or group chat: in a room a call starting
  /// is news, not a summons for everyone in it.
  ///
  /// Through the room's send path, so it is encrypted in an encrypted room as
  /// MSC4075 asks and as Element sends it; and sticky (MSC4354) where the
  /// homeserver supports it, so a device that comes back online while the
  /// ring is still live rings too.
  ///
  /// Best effort. Failing to ring is not a reason to fail the join — the call
  /// itself is up and the membership is published, so anybody looking at the
  /// channel still sees it.
  Future<void> _sendRing(Room room, String membershipEventId) async {
    try {
      await sendMaybeSticky(
        room,
        ringContent(
          membershipEventId: membershipEventId,
          ring: isPeopleChat(room),
        ),
        type: kRingEventType,
        stickyFor: kRingStickyFor(kDefaultRingLifetime),
      );
    } catch (error, stack) {
      debugPrint('[voice] could not ring ${room.id}: $error\n$stack');
    }
  }

  /// Withdraws our membership by writing empty content.
  ///
  /// Not a redaction: MatrixRTC represents "left" as a state event with `{}`
  /// content, and that is what every other client checks for.
  Future<void> _clearMembership(String matrixRoomId) async {
    final userId = client.userID;
    final deviceId = client.deviceID;
    if (userId == null || deviceId == null) return;

    await _membershipWrites.run(
      matrixRoomId,
      () => client.setRoomStateWithKey(
        matrixRoomId,
        kCallMemberEventType,
        MatrixRtcMembership.stateKeyFor(userId: userId, deviceId: deviceId),
        const {},
      ),
    );
  }

  /// Asks the homeserver to withdraw our membership if we stop checking in.
  ///
  /// The counterpart to `_clearMembership`, for the exits that run no code:
  /// a Task Manager kill, a crash, a power cut. Best-effort — a homeserver
  /// without MSC4140 simply leaves us with `expires` as before. See
  /// `delayed_leave.dart`.
  Future<void> _armDelayedLeave(Room room, LiveKitFocus focus) async {
    final userId = client.userID;
    final deviceId = client.deviceID;
    if (userId == null || deviceId == null) return;

    final delayedLeave = DelayedLeave(
      client: client,
      roomId: room.id,
      stateKey: MatrixRtcMembership.stateKeyFor(
        userId: userId,
        deviceId: deviceId,
      ),
      // Only reached when the server withdrew us despite our still being in the
      // call, which means the state event it wrote is wrong and we have to put
      // it back rather than quietly disappear from the channel.
      onServerWithdrewMembership: () => _publishMembership(room, focus),
    );
    _delayedLeave = delayedLeave;
    await delayedLeave.arm();
  }

  void _scheduleMembershipRefresh(Room room, LiveKitFocus focus) {
    _refreshTimer?.cancel();
    final period = kDefaultMembershipLifetime - _membershipRefreshLead;
    _refreshTimer = Timer.periodic(period, (_) async {
      if (_disposed || !isInCall) return;
      try {
        await _publishMembership(room, focus);
      } catch (error, stack) {
        debugPrint('[voice] membership refresh failed: $error\n$stack');
      }
    });
  }

  /// Plays [sound] if the settings want it.
  ///
  /// Other people's cues only while we are connected: the participants LiveKit
  /// clears out as our own connection goes down are not people leaving, and
  /// our own leave cue already covers that moment. Never while deafened —
  /// deafening is asking for quiet.
  void _cue(CallSound sound) {
    if (_disposed) return;
    final prefs = readPrefs();
    final wanted = switch (sound.kind) {
      CallSoundKind.presence => prefs.callSounds,
      CallSoundKind.others =>
        prefs.participantSounds &&
            !_deafened &&
            _status == CallStatus.connected,
      CallSoundKind.controls => prefs.controlSounds,
    };
    if (wanted) playSound(sound, prefs.appVolume);
  }

  // ---------------------------------------------------------------------------
  // LiveKit side
  // ---------------------------------------------------------------------------

  void _attachListeners() {
    final listener = _listener;
    if (listener == null) return;
    _roomRestarting = false;

    listener
      // A browser that has not seen a tap since the page loaded refuses to
      // play the call's audio; `resumeAudio` from the next tap lets it.
      ..on<lk.AudioPlaybackStatusChanged>((_) => _safeNotify())
      ..on<lk.RoomDisconnectedEvent>((event) {
        debugPrint('[voice] LiveKit disconnected: ${event.reason}');
        // Already leaving: nothing to add, and calling [leave] would count as
        // a hang-up during a switch.
        if (_disposed || _status == CallStatus.leaving) return;
        // The SFU dropped us. Tear the Matrix half down too, or we would keep
        // advertising a membership for a call we are no longer in.
        unawaited(leave());
      })
      ..on<lk.TrackSubscribedEvent>((event) {
        debugPrint(
          '[voice] subscribed ${event.publication.kind} from '
          '${event.participant.identity} enc=${event.publication.encryptionType}',
        );
        // The load-bearing re-application. A track that has just arrived is a
        // brand new object with gain 1.0 and `enabled` true — whether it
        // belongs to someone joining for the first time, someone rejoining, or
        // an ICE restart. Nothing in LiveKit carries the previous settings
        // across, so without this every reconnect quietly resets that person's
        // volume, which is exactly what "persistent across reconnects" means.
        unawaited(_reapplyAudioState());
        // In a browser the volume and the output go to livekit's audio
        // element, which `track.start()` makes only after this event has
        // gone out. Again once it is there.
        if (kIsWeb && event.publication.kind == lk.TrackType.AUDIO) {
          for (final wait in const [
            Duration(milliseconds: 300),
            Duration(seconds: 2),
          ]) {
            Future<void>.delayed(wait, () {
              if (!_disposed && _room != null) {
                unawaited(_reapplyAudioState());
              }
            });
          }
        }
        if (event.publication.kind == lk.TrackType.VIDEO) _applyVideoPolicy();
        _safeNotify();
      })
      ..on<lk.TrackUnsubscribedEvent>((_) => _safeNotify())
      ..on<lk.ParticipantConnectedEvent>((event) {
        debugPrint('[voice] participant joined ${event.participant.identity}');
        _cue(CallSound.otherJoin);
        _safeNotify();
      })
      ..on<lk.ParticipantDisconnectedEvent>((event) {
        // Somebody who leaves mid-sentence would otherwise keep their ring
        // until the next sampling tick noticed their track was gone.
        _audible = _audible.difference({event.participant.identity});
        _publishSpeaking();
        _cue(CallSound.otherLeave);
        _safeNotify();
      })
      ..on<lk.TrackMutedEvent>((_) => _safeNotify())
      ..on<lk.TrackUnmutedEvent>((_) {
        if (_status == CallStatus.leaving) _silence();
        _safeNotify();
      })
      // Our own publications. The camera and microphone toggles notify by hand
      // because they know when they succeeded, but screen shares are published
      // directly through `publishVideoTrack` and can also end from outside the
      // app entirely — Windows' own "stop sharing" banner unpublishes the
      // track without telling us. Without these two the grid would keep
      // drawing a share that has already stopped.
      ..on<lk.RoomReconnectingEvent>((_) => _roomRestarting = true)
      ..on<lk.RoomReconnectedEvent>((_) {
        _roomRestarting = false;
        unawaited(_refreshShareSound());
      })
      ..on<lk.LocalTrackPublishedEvent>((event) {
        _roomRestarting = false;
        _onShareTrackPublished(event);
        // Under way when the call was hung up.
        if (_status == CallStatus.leaving) _silence();
        if (event.publication.source == lk.TrackSource.screenShareVideo) {
          unawaited(_republishMembership());
        }
        _safeNotify();
      })
      ..on<lk.TrackPublishedEvent>((_) {
        _applyVideoPolicy();
        _safeNotify();
      })
      ..on<lk.LocalTrackUnpublishedEvent>((event) {
        final sid = event.publication.sid;
        // The browser ended the microphone mid-call: permission taken back,
        // or the headset unplugged. livekit takes the publication down by
        // itself; without this the button would go on saying "Mic" while
        // nothing is sent. Every removal of the app's own is either the
        // leave or happens with the blocked state already set.
        // Likewise the camera: taken by another app, or its permission
        // taken back. Turned off from inside, it is already off by now.
        // Not while the room itself goes: a dropped connection takes every
        // track down first, and none of that is a lost device.
        final roomUp =
            _status == CallStatus.connected &&
            _room?.connectionState == lk.ConnectionState.connected;
        if (event.publication.source == lk.TrackSource.camera &&
            roomUp &&
            _cameraOn) {
          _cameraOn = false;
          unawaited(_republishMembership());
        }
        if (kIsWeb &&
            event.publication.source == lk.TrackSource.microphone &&
            roomUp &&
            !_micBlocked) {
          _micBlocked = true;
          _micProblem = MicProblem.missing;
          _listenOnly = false;
          unawaited(() async {
            if (await microphonePermissionDenied() && _micBlocked) {
              _micProblem = MicProblem.refused;
              _safeNotify();
            }
          }());
        }
        for (final share in _shares.where((share) => share.videoSid == sid)) {
          unawaited(WaylandScreencast.stop(share.sourceId));
        }
        // Ended from outside the app — Windows' own "stop sharing" banner.
        // A share stopped from inside is already off the list by now, and has
        // had its cue.
        final track = event.publication.track;
        if (track != null &&
            event.publication.source == lk.TrackSource.screenShareVideo) {
          _endedShareTracks.add(track);
        }
        final hadShare = _shares.any((share) => share.videoSid == sid);
        _shares.removeWhere((share) => share.videoSid == sid);
        if (hadShare) {
          unawaited(_republishMembership());
          _cue(CallSound.streamStop);
        }
        _safeNotify();
      });

    // `ActiveSpeakersChangedEvent` is deliberately not listened to at all.
    // It is the SFU's opinion, decided against a threshold no client can
    // reach and reported a couple of times a second, and it was too
    // insensitive to be useful — quiet speech never tripped it. Levels are
    // measured here instead; see `audio_level_sampler.dart`.
  }

  /// Publishes who is audible, scoped to the call they are in.
  ///
  /// Remote people come from measured levels; we come from our own microphone
  /// against the threshold in settings. That asymmetry is the point: the
  /// requirement for other people is "any audio at all, however quiet", while
  /// the requirement for us is "am I over the breakpoint I set" — the same
  /// line the gate transmits on, so the ring is a direct readout of whether we
  /// are being sent.
  ///
  /// [ValueNotifier] only fires when the value differs, and
  /// [SpeakingParticipants] compares by value, so a steady state costs nothing.
  void _publishSpeaking() {
    if (_disposed) return;

    final identities = <String>{..._audible};
    final me = _room?.localParticipant?.identity;
    if (me != null && micLevel.value.speaking && !_micMuted) {
      identities.add(me);
    }

    speaking.value = SpeakingParticipants.fromIdentities(_roomId, identities);
  }

  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Capture options pinned to the chosen microphone.
  ///
  /// Selecting a device through `Hardware.selectAudioInput` is **not enough**
  /// on its own. That sets the native audio device module's recording endpoint,
  /// which is what makes output work, but the track is created by
  /// `getUserMedia` and takes its source from the capture constraints. With
  /// `deviceId` left null there is simply no constraint, so capture falls back
  /// to the platform default — a virtual cable here — and we publish silence
  /// while the settings dialog correctly shows the real microphone.
  ///
  /// `AudioCaptureOptions.toMediaConstraintsMap` turns this into
  /// `optional: [{sourceId: …}]` on native platforms.
  Future<lk.AudioCaptureOptions> _micCaptureOptions() async {
    final prefs = readPrefs();
    String? deviceId;
    try {
      // Awake, or the list is empty at exactly this moment — just before the
      // microphone is published there is no audio transceiver yet — and
      // capture falls back to the system default. See withAudioDevicesAwake.
      final (:inputs, outputs: _) = await listAudioDevices();
      deviceId = matchDevice(prefs.inputDevice, inputs)?.deviceId;
    } catch (error, stack) {
      debugPrint('[voice] resolving microphone failed: $error\n$stack');
    }
    // Null means "no constraint", which is the right behaviour when the user
    // has not chosen a device yet.
    return _micProcessing(deviceId: deviceId);
  }

  /// What suppresses the noise of a microphone opened with [_micProcessing]
  /// now. Read in the same turn as those options, and kept for
  /// [_holdNoiseFilter]: the settings may have changed by the time the
  /// microphone is open.
  MicSuppression _micSuppression() => debugMicAudioProcessing
      ? NoiseFilter.suppressionOf(readPrefs())
      : MicSuppression.none;

  /// Tells Hardline's own noise filter how this call's microphone is
  /// suppressed. Goes with [_micProcessing] wherever a microphone is opened
  /// or restarted: where the filter runs, WebRTC's suppressor is asked to
  /// stand down there.
  ///
  /// Never without a call, which [_teardown] relies on. [reopened] as in
  /// [NoiseFilter.open]: false before the microphone is opened, so that the
  /// filter runs from its first sound, and true once it is open.
  Future<void> _holdNoiseFilter(MicSuppression by, {bool reopened = true}) {
    if (_room == null) return NoiseFilter.close(this);
    return NoiseFilter.open(this, by, reopened: reopened);
  }

  /// The microphone processing switches, as capture options.
  lk.AudioCaptureOptions _micProcessing({String? deviceId}) {
    final prefs = readPrefs();
    return lk.AudioCaptureOptions(
      deviceId: deviceId,
      echoCancellation: debugMicAudioProcessing && prefs.echoCancellation,
      noiseSuppression:
          debugMicAudioProcessing && NoiseFilter.webRtcSuppression(prefs),
      autoGainControl: debugMicAudioProcessing && prefs.autoGainControl,
      highPassFilter: debugMicAudioProcessing && prefs.highPassFilter,
    );
  }

  /// Applies the microphone processing switches to a running call.
  ///
  /// The switches are capture constraints: flutter_webrtc reads them when it
  /// opens the microphone (`GetUserAudio` turns them into the source's
  /// `RTCAudioOptions`), and the desktop plugins offer no way to change them
  /// on a live source — livekit_client's `setAudioProcessingOptions` is
  /// implemented for Apple and Android only. So the track is restarted with
  /// the new options, the same in-place `replaceTrack` that switching the
  /// microphone uses (see [applyAudioDevices]): the publication, its sid and
  /// its frame cryptor survive, nothing renegotiates, and nobody else sees us
  /// go muted.
  ///
  /// While muted the options are only recorded; unmuting opens the microphone
  /// from them.
  Future<void> applyMicProcessing() async {
    await _restartMicWithProcessing();
    await _refreshShareSound();
  }

  Future<void> _restartMicWithProcessing() async {
    final track = _room?.localParticipant
        ?.getTrackPublicationBySource(lk.TrackSource.microphone)
        ?.track;
    // Not in a call: the next join reads the preferences itself.
    if (track is! lk.LocalAudioTrack) return;

    final wanted = await _micCaptureOptions();
    final suppression = _micSuppression();
    final current = track.currentOptions;
    final next = current.copyWith(
      echoCancellation: wanted.echoCancellation,
      noiseSuppression: wanted.noiseSuppression,
      autoGainControl: wanted.autoGainControl,
      highPassFilter: wanted.highPassFilter,
    );
    final same = sameMicProcessing(next, current);
    // Before the restart, and without one too: the filter is switched as it
    // runs, and off to strong changes nothing that WebRTC is asked for. Not
    // waited for here: the options just read are applied in the same turn,
    // or two changes in a row would both start from the old ones.
    final told = _holdNoiseFilter(suppression, reopened: false);
    if (same) return told;

    try {
      if (track.muted) {
        track.currentOptions = next;
        await told;
      } else {
        await track.restartTrack(next);
        await told;
        // Open again, and WebRTC told how it is suppressed.
        await _holdNoiseFilter(suppression);
        // A restarted track is a new one, and starts switched on.
        _levels.applyPushToTalk();
      }
      debugPrint(
        '[voice] microphone processing -> '
        'echo ${next.echoCancellation}, noise ${next.noiseSuppression}, '
        'gain ${next.autoGainControl}, high-pass ${next.highPassFilter}',
      );
    } catch (error, stack) {
      debugPrint(
        '[voice] changing microphone processing failed: $error\n$stack',
      );
      // As in `applyAudioDevices`: the restart stopped the old capture
      // first, so a refusal leaves nothing being sent.
      final problem = kIsWeb ? microphoneProblemOf(error) : null;
      final participant = _room?.localParticipant;
      if (problem != null && participant != null) {
        await _microphoneLost(participant, problem);
      }
    }
  }

  /// Applies the remembered microphone and output device.
  ///
  /// Necessary because livekit_client does **not** follow the operating
  /// system's default: `Hardware._internal` takes
  /// `devices.firstWhereOrNull(...)`, the first entry the platform enumerates.
  /// On a machine with a virtual audio cable installed that is typically the
  /// cable, so capture reads silence and playback goes into a loopback nobody
  /// is listening to — while connection, publication and subscription all
  /// report success.
  ///
  /// Safe to call outside a call, and safe to call when only the *output*
  /// changed: selecting a device is global state in livekit_client rather than
  /// a property of the room, and the microphone half below no-ops unless the
  /// input actually moved.
  Future<void> applyAudioDevices() async {
    final prefs = readPrefs();

    // A browser picks the microphone through the capture options below, and
    // the output per audio element, in `_applyAudioOnce`. livekit_client's
    // `Hardware.select…` do nothing there.
    if (kIsWeb) {
      final (:inputs, :outputs) = await listAudioDevices();
      _browserOutput = browserCanChooseAudioOutput()
          ? matchDevice(prefs.outputDevice, outputs)?.deviceId
          : null;
      // The microphone: restarted in place on the chosen one, as
      // `applyMicProcessing` does for its switches. Before the browser gave
      // permission the list has no ids, so this also runs once it did.
      // "System default" is an empty id: livekit sends no deviceId for it,
      // and `copyWith` cannot set one back to null. A stored choice that
      // matches nothing (not named yet, or unplugged) changes nothing.
      final input = matchDevice(prefs.inputDevice, inputs);
      final wanted = prefs.inputDevice == null ? '' : input?.deviceId;
      final mic = _room?.localParticipant
          ?.getTrackPublicationBySource(lk.TrackSource.microphone)
          ?.track;
      if (wanted != null &&
          mic is lk.LocalAudioTrack &&
          (mic.currentOptions.deviceId ?? '') != wanted) {
        final next = mic.currentOptions.copyWith(deviceId: wanted);
        try {
          if (mic.muted) {
            mic.currentOptions = next;
          } else {
            await mic.restartTrack(next);
            _levels.applyPushToTalk();
          }
        } catch (error, stack) {
          debugPrint('[voice] switching microphone failed: $error\n$stack');
          // `restartTrack` stops the old capture before it asks for the new
          // one, so a refusal leaves nothing being sent.
          final problem = microphoneProblemOf(error);
          final participant = _room?.localParticipant;
          if (problem != null && participant != null) {
            await _microphoneLost(participant, problem);
          }
        }
      }
      await _reapplyAudioState();
      // Everything below is the desktop's way of doing the same; a second
      // switch here could only fail unseen.
      return;
    }

    // Listed and selected with the native module awake. Asleep it lists
    // nothing, so neither choice was ever applied when joining — the moment
    // this runs, before the microphone is published, is exactly when no
    // audio transceiver exists. See `withAudioDevicesAwake`.
    {
      await withAudioDevicesAwake(() async {
        final (:inputs, :outputs) = await listAudioDevices();

        try {
          final input = matchDevice(prefs.inputDevice, inputs);
          if (input != null) {
            await lk.Hardware.instance.selectAudioInput(input);
            debugPrint('[voice] microphone -> ${input.label}');
          }
        } catch (error, stack) {
          debugPrint('[voice] selecting microphone failed: $error\n$stack');
        }

        try {
          final output = matchDevice(prefs.outputDevice, outputs);
          if (output != null) {
            await lk.Hardware.instance.selectAudioOutput(output);
            debugPrint('[voice] output -> ${output.label}');
          }
        } catch (error, stack) {
          debugPrint('[voice] selecting output failed: $error\n$stack');
        }
      });
    }

    // `selectAudioInput` above moved the native device module's recording
    // index, which is not enough on its own: a capture already running was
    // opened by `getUserMedia` and keeps reading the old endpoint until the
    // track is recreated. So the live track has to be pointed at the new
    // device explicitly, or the setting appears to do nothing mid-call.
    final track = _room?.localParticipant
        ?.getTrackPublicationBySource(lk.TrackSource.microphone)
        ?.track;
    // Also the "nothing published yet" case, which is every call to this
    // during joining — the caller publishes the microphone right afterwards
    // with these same options.
    if (track is! lk.LocalAudioTrack) return;

    final deviceId = (await _micCaptureOptions()).deviceId;
    // Null means the user has not chosen a microphone, or the one they chose
    // is not plugged in. Neither is a reason to disturb a working capture.
    if (deviceId == null) return;

    try {
      // Deliberately **not** a mute/unmute cycle, which is what this used to
      // be. `setMicrophoneEnabled(false)` mutes the publication and signals
      // that to the SFU, so everyone else watched us go muted and back for a
      // device change they should never have noticed — and worse,
      // `setMicrophoneEnabled(true, audioCaptureOptions: …)` *ignores* those
      // options when a publication already exists, so the new device never
      // reached the track at all.
      //
      // `setDeviceId` updates the capture options and restarts the track in
      // place: `replaceTrack` on the existing sender, so the publication, its
      // sid and its frame cryptor all survive and nothing renegotiates. It
      // no-ops when the device is unchanged, and while muted it records the
      // choice without reopening the hardware — unmuting restarts from it.
      await track.setDeviceId(deviceId);
      _levels.applyPushToTalk();
    } catch (error, stack) {
      debugPrint('[voice] switching microphone failed: $error\n$stack');
    }
  }

  /// Publishes the microphone on joining.
  ///
  /// With push to talk in force and the key not held, the track is switched
  /// off **before** it is published, so not even the first packets of the
  /// call carry the room. `setMicrophoneEnabled` creates and publishes in one
  /// step and leaves no moment to do that in; this is the same two steps it
  /// takes, with the switch between them. Without push to talk it is left to
  /// LiveKit exactly as before.
  Future<lk.LocalTrackPublication?> _publishMicrophone(
    lk.Room room,
    lk.AudioCaptureOptions captureOptions,
  ) async {
    final participant = room.localParticipant;
    if (participant == null) return null;
    try {
      final publication = await _publishMicrophoneOnce(
        participant,
        captureOptions,
      );
      _micBlocked = false;
      return publication;
    } catch (error) {
      // A browser that was told no, now or earlier, refuses the microphone
      // with a permission error. That is not a failed join: the call goes on
      // listen only, and the control bar says why (`MicBlockedCard`).
      final problem = kIsWeb ? microphoneProblemOf(error) : null;
      if (problem == null) rethrow;
      debugPrint('[voice] the browser refused the microphone: $error');
      _micBlocked = true;
      _micProblem = problem;
      return null;
    }
  }

  Future<lk.LocalTrackPublication?> _publishMicrophoneOnce(
    lk.LocalParticipant participant,
    lk.AudioCaptureOptions captureOptions,
  ) async {
    if (!readPrefs().pushToTalkActive || pushToTalk.value) {
      return participant.setMicrophoneEnabled(
        true,
        audioCaptureOptions: captureOptions,
      );
    }
    final track = await lk.LocalAudioTrack.create(captureOptions);
    track.mediaStreamTrack.enabled = false;
    try {
      return await participant.publishAudioTrack(track);
    } catch (_) {
      await track.stop();
      rethrow;
    }
  }

  /// Lists the audio hardware and what LiveKit picked.
  ///
  /// Worth its own log because livekit_client does **not** follow the operating
  /// system's default device. `Hardware._internal` selects
  /// `devices.firstWhereOrNull(...)` — literally the first entry the platform
  /// enumerates, which on Windows is frequently a virtual or unused endpoint.
  /// Playback then goes somewhere the user is not listening, and capture comes
  /// from a microphone that is not in front of them, while every other part of
  /// the stack reports success.
  ///
  /// That selection also runs in an `unawaited` future inside a singleton
  /// constructor, so it can still be unresolved at connect time — another
  /// reason to print what it actually ended up with rather than assume.
  Future<void> logAudioDevices() async {
    try {
      final (:inputs, :outputs) = await listAudioDevices();

      debugPrint(
        '[voice] audio devices\n'
        '  selected in : ${lk.Hardware.instance.selectedAudioInput?.label}\n'
        '  selected out: ${lk.Hardware.instance.selectedAudioOutput?.label}',
      );
      for (final device in inputs) {
        debugPrint('  input       : ${device.label}  [${device.deviceId}]');
      }
      for (final device in outputs) {
        debugPrint('  output      : ${device.label}  [${device.deviceId}]');
      }
      if (inputs.isEmpty) {
        debugPrint('[voice] WARNING: no microphone enumerated at all');
      }
      if (outputs.isEmpty) {
        debugPrint('[voice] WARNING: no audio output enumerated at all');
      }
    } catch (error, stack) {
      debugPrint('[voice] enumerating audio devices failed: $error\n$stack');
    }
  }

  /// Dumps the state that decides whether audio can flow.
  ///
  /// Silence has several indistinguishable causes — wrong LiveKit room, mic
  /// never published, tracks arriving but encrypted, nobody actually connected
  /// — and all of them look identical from the UI. Each line below separates
  /// two of those cases, which is why this logs rather than guesses.
  void logDiagnostics(String phase) {
    final room = _room;
    if (room == null) {
      debugPrint('[voice] diagnostics ($phase): no room');
      return;
    }

    final local = room.localParticipant;
    debugPrint(
      '[voice] diagnostics ($phase)\n'
      '  connection : ${room.connectionState}\n'
      // The LiveKit room name is a SHA-256 of (matrix room, slot). If two
      // clients disagree on the slot they get different names here and never
      // meet, while everything else reports success.
      '  lk room    : ${room.name}\n'
      '  identity   : ${local?.identity}\n'
      '  remotes    : ${room.remoteParticipants.length}',
    );

    final localPublications =
        local?.trackPublications.values.toList() ??
        const <lk.LocalTrackPublication>[];
    for (final publication in localPublications) {
      debugPrint(
        '  local track: ${publication.kind} sid=${publication.sid} '
        'muted=${publication.muted} enc=${publication.encryptionType}',
      );
      // What the track is really capturing from, as opposed to what the
      // settings dialog claims — the two disagreeing is what publishes silence.
      //
      // `label` is useless here: flutter_webrtc's Windows backend returns a
      // bare track GUID rather than a device name. `getSettings()` is passed
      // straight through from the native getUserMedia response, so whatever
      // the platform knows about the chosen source shows up there.
      final track = publication.track;
      if (track != null) {
        debugPrint('    settings: ${track.mediaStreamTrack.getSettings()}');
      }
    }

    for (final participant in room.remoteParticipants.values) {
      debugPrint('  remote     : ${participant.identity}');
      for (final publication in participant.trackPublications.values) {
        // `subscribed=false` means we never asked for the track; an
        // `encryptionType` other than none means it arrives but we cannot
        // decode it without the E2EE keys. Those need opposite fixes.
        debugPrint(
          '    track    : ${publication.kind} sid=${publication.sid} '
          'subscribed=${publication.subscribed} muted=${publication.muted} '
          'enc=${publication.encryptionType}',
        );
      }
    }
  }

  /// Silent once disposed.
  ///
  /// [dispose] starts a teardown it does not wait for — it has to, so a hard
  /// exit still withdraws the membership — and that teardown disconnects the
  /// LiveKit room, whose events land in handlers that notify. Each of those
  /// would otherwise be a "used after being disposed" assertion, one per
  /// event, on every account switch.
  @override
  void notifyListeners() {
    if (_disposed) return;
    // In a browser, closing the tab is hanging up; let the browser ask first.
    if (kIsWeb) {
      setLeaveWarning(
        inCall:
            _status == CallStatus.connected || _status == CallStatus.joining,
      );
    }
    // Here rather than where the microphone changes: the browser taking it
    // away, a retry and the button all end up here.
    if (_status == CallStatus.connected) _muteAnnouncer.check();
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    // Directly: `notifyListeners`, which keeps it in step otherwise, does
    // nothing once disposed.
    if (kIsWeb) setLeaveWarning(inCall: false);
    _shareSoundTimer?.cancel();
    unawaited(_portalEnded?.cancel());
    for (final share in _shares) {
      unawaited(WaylandScreencast.stop(share.sourceId));
    }
    _outliveOldLeave?.cancel();
    _muteAnnouncer.stop();
    _refreshTimer?.cancel();
    _quality.stop();
    // Stops the heartbeat but deliberately leaves the scheduled withdrawal
    // standing. `_teardown` below cancels it properly if it gets that far; if
    // it does not, having the server withdraw us is precisely what we want.
    _delayedLeave?.dispose();
    // Best effort: without this a hard exit leaves our membership advertised
    // until it expires, showing us in a channel we are not in.
    unawaited(_teardown(_roomId));
    speaking.dispose();
    micLevel.dispose();
    pushToTalk.dispose();
    assert(() {
      liveInstanceCount--;
      return true;
    }());
    super.dispose();
  }
}

/// Thrown inside [LiveKitCallController.join] once a newer join or a leave has
/// overtaken it. Never reaches the user.
class _JoinAbandoned implements Exception {
  const _JoinAbandoned();
}

/// An error whose message is safe to show a user.
class _VoiceUserError implements Exception {
  _VoiceUserError(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A remote camera or screen hidden for this computer.
@immutable
class HiddenStream {
  const HiddenStream({
    required this.userId,
    required this.identity,
    required this.screen,
  });

  final String userId;
  final String identity;
  final bool screen;

  /// Matches the tile key scheme closely enough to be unique.
  String get key => '$identity|hidden|${screen ? 'screen' : 'camera'}';
}

lk.VideoEncoding _screenEncoding(ScreenShareFps fps, int kbps) =>
    lk.VideoEncoding(maxBitrate: kbps * 1000, maxFramerate: fps.value);

/// How a screen is captured. LiveKit's own default is 15 frames a second.
@visibleForTesting
lk.ScreenShareCaptureOptions screenCaptureOptions(
  ScreenShareFps fps, {
  String? sourceId,
}) => lk.ScreenShareCaptureOptions(
  sourceId: sourceId,
  // The desktop capturers read this one, a browser the one in [params].
  maxFrameRate: fps.value.toDouble(),
  params: lk.VideoParameters(
    dimensions: lk.VideoDimensionsPresets.h1080_169,
    encoding: _screenEncoding(fps, screenShareKbps(fps).full),
  ),
);

/// How a screen share is sent; with [layers] in lower qualities too.
///
/// LiveKit's default is two layers, full and half size. "Receive video up to
/// 720p" then had nothing between 1080p and 540p to switch to, and looked as
/// if it did nothing. 360p and 720p layers give every step of that setting
/// its own. All run at the same frame rate, which is limited separately.
@visibleForTesting
lk.VideoPublishOptions screenPublishOptions(
  ScreenShareFps fps, {
  required bool layers,
}) {
  final kbps = screenShareKbps(fps);
  return lk.VideoPublishOptions(
    simulcast: layers,
    screenShareEncoding: _screenEncoding(fps, kbps.full),
    screenShareSimulcastLayers: [
      lk.VideoParameters(
        dimensions: const lk.VideoDimensions(640, 360),
        encoding: _screenEncoding(fps, kbps.p360),
      ),
      lk.VideoParameters(
        dimensions: const lk.VideoDimensions(1280, 720),
        encoding: _screenEncoding(fps, kbps.p720),
      ),
    ],
  );
}

/// How a screen share's audio is sent: stereo Opus at 128 kbit/s, without
/// DTX.
///
/// It is music or a game far more often than a voice, so it gets what music
/// needs. Stereo keeps the left/right image the Windows loopback captures
/// (`stereo` is a Hardline patch to livekit_client, and the capturer's
/// downmix to mono is patched out of flutter_webrtc; see
/// third_party/README.md). 128 kbit/s is LiveKit's own "high quality stereo"
/// preset and, for two channels, the same as the microphone's default for
/// one. DTX stops sending during silence, which suits speech and cuts the
/// fade-out of a song; there is no silence worth saving here.
///
/// Independent of the microphone bitrate setting, which is about a voice.
@visibleForTesting
const kScreenAudioPublishOptions = lk.AudioPublishOptions(
  encoding: lk.AudioEncoding(maxBitrate: 128 * 1000),
  dtx: false,
  stereo: true,
);

/// Whether [a] and [b] process the microphone the same way.
@visibleForTesting
bool sameMicProcessing(lk.AudioCaptureOptions a, lk.AudioCaptureOptions b) =>
    a.echoCancellation == b.echoCancellation &&
    a.noiseSuppression == b.noiseSuppression &&
    a.autoGainControl == b.autoGainControl &&
    a.highPassFilter == b.highPassFilter;

/// Thrown inside [LiveKitCallController.startBrowserScreenShare] when the call
/// ended or changed while the browser's dialog was open, or the share was
/// stopped from the browser before it was set up.
class _StaleShare implements Exception {
  const _StaleShare();
}
