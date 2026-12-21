// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:matrix/matrix.dart';
import 'package:webrtc_interface/webrtc_interface.dart' as webrtc;

import '../../../core/platform/browser_media.dart'
    if (dart.library.js_interop) '../../../core/platform/browser_media_web.dart';
import '../../../core/providers/injected_providers.dart';
import '../call_sounds.dart';
import '../voice_prefs_controller.dart';
import '../../../l10n/l10n.dart';

/// One-to-one calls the old way (`m.call.invite`, peer to peer over WebRTC),
/// as Element makes them in a direct chat and FluffyChat everywhere.
///
/// Hardline's own calls are MatrixRTC on LiveKit, a room-wide voice
/// channel. These are for ringing one person, and for answering whoever
/// rings this account that way. The protocol is the SDK's ([VoIP]); this
/// is the part it leaves to the app: media, the ringtone, and a place for
/// the call to show up.
///
/// One call at a time. A second invite while one is going is turned down
/// by the SDK as busy ([canHandleNewCall]).
class DirectCalls extends ChangeNotifier implements WebRTCDelegate {
  DirectCalls(this.client, {String? Function()? microphone})
    : _microphone = microphone ?? (() => null) {
    _voip = VoIP(client, this);
  }

  final Client client;
  final String? Function() _microphone;
  late final VoIP _voip;

  CallSession? _call;
  final _subscriptions = <StreamSubscription<Object?>>[];
  Timer? _ringtone;

  /// The call ringing, being placed, or going on. Null when there is none.
  CallSession? get call => _call;

  /// When it was answered, for the timer on the card.
  DateTime? connectedAt;

  /// In a browser: the microphone was refused, missing or held elsewhere,
  /// so this call goes on listen only rather than ending.
  bool get micUnavailable => (mediaDevices as _CallMediaDevices).unavailable;

  /// Rings [userId] in [room], with the camera when [video].
  Future<void> start(Room room, String userId, {bool video = false}) async {
    if (_call != null) throw StateError(l10n.callAlreadyGoing);
    // An outgoing call cannot go on listen only: with nothing to send, no
    // offer is made and the other side is never rung. So a browser is asked
    // first, and a refusal is said here rather than ringing forever.
    if (kIsWeb) {
      try {
        final probe = await rtc.navigator.mediaDevices.getUserMedia({
          'audio': true,
        });
        for (final track in probe.getTracks()) {
          await track.stop();
        }
      } catch (error) {
        final problem = microphoneProblemOf(error);
        if (problem == null) rethrow;
        throw StateError(switch (problem) {
          MicProblem.refused => l10n.micBlocked,
          MicProblem.missing => l10n.micMissing,
          MicProblem.busy => l10n.micBusy,
        });
      }
    }
    await _voip.inviteToCall(
      room,
      video ? CallType.kVideo : CallType.kVoice,
      userId: userId,
    );
  }

  Future<void> answer() async => _call?.answer();

  /// Answers a video call without the camera. The camera was opened while
  /// it rang, so its track is switched off before the answer goes out, not
  /// after: otherwise the caller would see a moment of it. The mute is then
  /// told to the other side the usual way.
  Future<void> answerWithoutCamera() async {
    final call = _call;
    if (call == null) return;
    for (final track
        in call.localUserMediaStream?.stream?.getVideoTracks() ?? const []) {
      track.enabled = false;
    }
    await call.answer();
    await call.setLocalVideoMuted(true);
    notifyListeners();
  }

  Future<void> decline() async => _call?.reject();

  Future<void> hangUp() async =>
      _call?.hangup(reason: CallErrorCode.userHangup);

  Future<void> setMuted(bool muted) async {
    await _call?.setMicrophoneMuted(muted);
    notifyListeners();
  }

  Future<void> setCameraOff(bool off) async {
    final call = _call;
    if (call == null) return;
    // A call with no picture yet (answered without the camera after a
    // refusal) gets one by asking again, and the SDK hangs up when that
    // fails. So a browser is asked first, and a refusal only leaves the
    // camera off.
    final picture =
        call.localUserMediaStream?.stream?.getVideoTracks().isNotEmpty ?? false;
    if (kIsWeb && !off && !picture) {
      try {
        final probe = await rtc.navigator.mediaDevices.getUserMedia({
          'audio': true,
          'video': true,
        });
        for (final track in probe.getTracks()) {
          await track.stop();
        }
      } catch (error) {
        if (microphoneProblemOf(error) == null) rethrow;
        debugPrint('[voice] the browser would not give the camera: $error');
        notifyListeners();
        return;
      }
    }
    await call.setLocalVideoMuted(off);
    notifyListeners();
  }

  void _follow(CallSession session) {
    _cancelSubscriptions();
    _call = session;
    connectedAt = null;
    _subscriptions
      ..add(
        session.onCallStateChanged.stream.listen((state) {
          if (state == CallState.kConnected) {
            connectedAt ??= DateTime.now();
            _stopRingtone();
          }
          if (state == CallState.kEnded) _end(session);
          notifyListeners();
        }),
      )
      ..add(
        session.onCallStreamsChanged.stream.listen((_) => notifyListeners()),
      )
      ..add(session.onCallEventChanged.stream.listen((_) => notifyListeners()));
    notifyListeners();
  }

  void _end(CallSession session) {
    // An invite can end before it was ever shown (the microphone refused),
    // with its ringtone already going.
    if (_call != null && _call != session) return;
    _cancelSubscriptions();
    _stopRingtone();
    _call = null;
    connectedAt = null;
    notifyListeners();
  }

  void _cancelSubscriptions() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }

  void _stopRingtone() {
    _ringtone?.cancel();
    _ringtone = null;
  }

  @override
  void dispose() {
    _cancelSubscriptions();
    _stopRingtone();
    unawaited(_call?.hangup(reason: CallErrorCode.userHangup));
    super.dispose();
  }

  // --- WebRTCDelegate ------------------------------------------------------

  @override
  final webrtc.MediaDevices mediaDevices = _CallMediaDevices();

  @override
  Future<rtc.RTCPeerConnection> createPeerConnection(
    Map<String, dynamic> configuration, [
    Map<String, dynamic> constraints = const {},
  ]) => rtc.createPeerConnection(configuration, constraints);

  @override
  Future<void> playRingtone() async {
    _stopRingtone();
    playCallSound(CallSound.otherJoin);
    _ringtone = Timer.periodic(
      const Duration(milliseconds: 1600),
      (_) => playCallSound(CallSound.otherJoin),
    );
  }

  @override
  Future<void> stopRingtone() async => _stopRingtone();

  @override
  Future<void> registerListeners(CallSession session) async {
    final mic = _microphone();
    (mediaDevices as _CallMediaDevices)
      ..microphone = mic
      ..incoming = session.direction == CallDirection.kIncoming
      ..first = true
      ..unavailable = false;
  }

  @override
  Future<void> handleNewCall(CallSession session) async {
    if (session.isGroupCall) return;
    _follow(session);
  }

  @override
  Future<void> handleCallEnded(CallSession session) async => _end(session);

  @override
  Future<void> handleMissedCall(CallSession session) async => _end(session);

  // Group calls are Hardline's own, over LiveKit; the SDK's Famedly-only
  // group calls are not answered here.
  @override
  Future<void> handleNewGroupCall(GroupCallSession groupCall) async {}

  @override
  Future<void> handleGroupCallEnded(GroupCallSession groupCall) async {}

  @override
  bool get isWeb => kIsWeb;

  @override
  bool get canHandleNewCall => _call == null;

  @override
  EncryptionKeyProvider? get keyProvider => null;
}

/// The system's media devices as the SDK sees them, with two differences.
///
/// The SDK sets `ondevicechange` on what it is given, and the global one is
/// LiveKit's: handing it over would leave the voice channels deaf to a
/// headset being plugged in. And the microphone chosen in the voice settings
/// is asked for, not the system default.
class _CallMediaDevices extends webrtc.MediaDevices {
  String? microphone;

  /// See [DirectCalls.micUnavailable].
  bool unavailable = false;

  /// Whether the call asking is one being answered. Only those may go on
  /// listen only; see [DirectCalls.start].
  bool incoming = false;

  /// Whether the next request is the call's first. Only that one falls
  /// back: later ones (the camera switched on mid-call) replace the tracks
  /// that work with whatever comes back, so a refusal there must stay one.
  bool first = false;

  webrtc.MediaDevices get _system => rtc.navigator.mediaDevices;

  @override
  Future<webrtc.MediaStream> getUserMedia(
    Map<String, dynamic> constraints,
  ) async {
    final fallBack = first;
    first = false;
    if (!kIsWeb || !fallBack) return _ask(constraints);
    // The SDK asks while the call still rings, and hangs up when that
    // fails. A browser that refuses, or has no microphone to give, should
    // not end the call unseen: without the camera first, then, for a call
    // being answered, with nothing, listen only, like a voice channel.
    try {
      return await _ask(constraints);
    } catch (error) {
      if (microphoneProblemOf(error) == null) rethrow;
      if (constraints['video'] != null && constraints['video'] != false) {
        try {
          return await _ask({...constraints, 'video': false});
        } catch (error) {
          if (microphoneProblemOf(error) == null) rethrow;
        }
      }
      if (!incoming) rethrow;
      debugPrint('[voice] direct call goes on listen only: $error');
      unavailable = true;
      return rtc.createLocalMediaStream('hardline-listen-only');
    }
  }

  Future<webrtc.MediaStream> _ask(Map<String, dynamic> constraints) {
    final mic = microphone;
    final audio = constraints['audio'];
    if (mic != null && audio is Map) {
      constraints = {
        ...constraints,
        'audio': {
          ...audio,
          // A browser reads only the standard constraint; `sourceId` is the
          // native plugins'. Ideal rather than exact, so a microphone
          // unplugged since it was chosen falls back to the default instead
          // of failing the call.
          if (kIsWeb)
            'deviceId': {'ideal': mic}
          else
            'optional': [
              {'sourceId': mic},
            ],
        },
      };
    }
    return _system.getUserMedia(constraints);
  }

  @override
  Future<webrtc.MediaStream> getDisplayMedia(
    Map<String, dynamic> constraints,
  ) => _system.getDisplayMedia(constraints);

  @override
  Future<List<dynamic>> getSources() =>
      // Still abstract in the interface, so passed through.
      // ignore: deprecated_member_use
      _system.getSources();

  @override
  Future<List<webrtc.MediaDeviceInfo>> enumerateDevices() =>
      _system.enumerateDevices();
}

/// The account's one-to-one calls. Read by the shell's background workers,
/// so an invite rings from the first sync. Widgets listen to it directly
/// (it is a [ChangeNotifier]).
final directCallsProvider = Provider<DirectCalls>((ref) {
  final client = ref.watch(clientProvider);
  final calls = DirectCalls(
    client,
    microphone: () => ref.read(voicePrefsProvider).inputDevice?.deviceId,
  );
  ref.onDispose(calls.dispose);
  return calls;
});
