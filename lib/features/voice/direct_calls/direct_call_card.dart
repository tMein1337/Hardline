// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:matrix/matrix.dart';

import '../../people/starting_chats.dart';
import '../../../core/matrix/group_chats.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../../phone/phone_call.dart' show PhoneCallButton;
import '../../phone/phone_layout.dart';
import 'direct_calls.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// Puts the one-to-one call over whatever screen is open: ringing, being
/// placed, or going on. Mounted around the shell, as the verification
/// request is.
class DirectCallLayer extends ConsumerWidget {
  const DirectCallLayer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final calls = ref.watch(directCallsProvider);
    return ListenableBuilder(
      listenable: calls,
      child: child,
      builder: (context, child) {
        final call = calls.call;
        if (call == null) return child!;
        // A phone gives the call the whole screen, ringing or not: a card at
        // the top would be the size of a notification, and the buttons the
        // size of a fingertip.
        if (isPhoneLayout(context)) {
          return Stack(
            children: [
              child!,
              Positioned.fill(
                child: DirectCallCard(
                  key: ValueKey(call.callId),
                  calls: calls,
                  call: call,
                  fullScreen: true,
                ),
              ),
            ],
          );
        }
        return Stack(
          children: [
            child!,
            Positioned(
              top: 16,
              left: 0,
              right: 0,
              child: Center(
                child: SizedBox(
                  width: 360,
                  child: DirectCallCard(
                    key: ValueKey(call.callId),
                    calls: calls,
                    call: call,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// What a call phase means for the card.
enum DirectCallPhase { incoming, outgoing, connecting, connected, ending }

DirectCallPhase directCallPhase(CallState state, {required bool outgoing}) =>
    switch (state) {
      CallState.kRinging => DirectCallPhase.incoming,
      CallState.kConnected => DirectCallPhase.connected,
      CallState.kEnding || CallState.kEnded => DirectCallPhase.ending,
      CallState.kFledgling ||
      CallState.kInviteSent ||
      CallState.kWaitLocalMedia ||
      CallState.kCreateOffer =>
        outgoing ? DirectCallPhase.outgoing : DirectCallPhase.connecting,
      CallState.kCreateAnswer ||
      CallState.kConnecting => DirectCallPhase.connecting,
    };

class DirectCallCard extends StatefulWidget {
  const DirectCallCard({
    super.key,
    required this.calls,
    required this.call,
    this.fullScreen = false,
  });

  final DirectCalls calls;
  final CallSession call;

  /// The phone's version: the whole screen, a large picture of who calls,
  /// and 72 px buttons with their words under them.
  final bool fullScreen;

  @override
  State<DirectCallCard> createState() => _DirectCallCardState();
}

class _DirectCallCardState extends State<DirectCallCard> {
  /// [answer], unless the room is not known to be encrypted yet.
  Future<void> Function() _answering(Future<void> Function() answer) =>
      () async {
        if (isHeldBack(context, call.room.id, calling: true)) return;
        await answer();
      };

  final _remote = rtc.RTCVideoRenderer();
  final _local = rtc.RTCVideoRenderer();
  bool _renderersReady = false;
  Timer? _clock;

  CallSession get call => widget.call;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.calls.connectedAt != null) setState(() {});
    });
    // A browser plays the other side through the renderer's audio element, so
    // a voice call needs one there too. On the desktop WebRTC plays by itself.
    if (call.type == CallType.kVideo || kIsWeb) _initRenderers();
  }

  Future<void> _initRenderers() async {
    try {
      await _remote.initialize();
      await _local.initialize();
      if (mounted) setState(() => _renderersReady = true);
    } catch (error) {
      debugPrint('[direct call] video: $error');
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    if (_renderersReady) {
      _remote.srcObject = null;
      _local.srcObject = null;
    }
    unawaited(_remote.dispose());
    unawaited(_local.dispose());
    super.dispose();
  }

  String get _name {
    final userId = call.remoteUserId ?? call.room.directChatMatrixID;
    if (userId == null) {
      return displaySafeName(call.room.shownName());
    }
    return displaySafeName(
      call.room.unsafeGetUserFromMemoryOrFallback(userId).calcDisplayname(),
    );
  }

  String _elapsed(DateTime since) {
    final seconds = DateTime.now().difference(since).inSeconds;
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final phase = directCallPhase(call.state, outgoing: call.isOutgoing);
    final video = call.type == CallType.kVideo;
    final userId = call.remoteUserId ?? call.room.directChatMatrixID ?? '';
    final user = call.room.unsafeGetUserFromMemoryOrFallback(userId);

    if (_renderersReady) {
      final remote = call.remoteUserMediaStream?.stream;
      final local = call.localUserMediaStream?.stream;
      if (_remote.srcObject != remote) _remote.srcObject = remote;
      if (_local.srcObject != local) _local.srcObject = local;
      // On the desktop the volume is the track's; see DirectCalls.applyVolume.
      if (kIsWeb) unawaited(_remote.setVolume(widget.calls.volume));
    }

    final phaseText = switch (phase) {
      DirectCallPhase.incoming => video ? l10n.videoCall : l10n.voiceCall,
      DirectCallPhase.outgoing => l10n.ringing,
      DirectCallPhase.connecting => l10n.connecting,
      DirectCallPhase.connected => _elapsed(
        widget.calls.connectedAt ?? DateTime.now(),
      ),
      DirectCallPhase.ending => l10n.callEnded,
    };
    // Listen only in a browser: said here, since the call has no card of
    // its own for it.
    final status = widget.calls.micUnavailable
        ? '$phaseText · ${l10n.micBlocked}'
        : phaseText;

    Widget round(
      IconData icon,
      String tooltip,
      VoidCallback? onPressed, {
      Color? fill,
      Key? key,
    }) => Padding(
      padding: const EdgeInsets.only(left: 8),
      child: IconButton.filled(
        key: key,
        tooltip: tooltip,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          backgroundColor: fill ?? colors.textHeader.withValues(alpha: 0.12),
          foregroundColor: fill == null ? colors.textHeader : Colors.white,
        ),
        icon: Icon(icon, size: 20),
      ),
    );

    if (widget.fullScreen) {
      return _fullScreen(context, phase: phase, status: status, user: user);
    }

    final buttons = switch (phase) {
      DirectCallPhase.incoming => [
        round(
          Icons.call_end,
          l10n.decline,
          widget.calls.decline,
          fill: colors.danger,
          key: const Key('direct_call_decline'),
        ),
        round(
          video ? Icons.videocam : Icons.call,
          l10n.answer,
          _answering(widget.calls.answer),
          fill: colors.success,
          key: const Key('direct_call_answer'),
        ),
      ],
      DirectCallPhase.ending => const <Widget>[],
      _ => [
        // Listen only: no microphone to switch, as the status line says.
        if (!widget.calls.micUnavailable)
          round(
            call.isMicrophoneMuted ? Icons.mic_off : Icons.mic,
            call.isMicrophoneMuted ? l10n.unmute : l10n.mute,
            () => widget.calls.setMuted(!call.isMicrophoneMuted),
          ),
        if (video && widget.calls.canSwitchCamera)
          round(
            call.isLocalVideoMuted ? Icons.videocam_off : Icons.videocam,
            call.isLocalVideoMuted ? l10n.turnCamera : l10n.turnCameraOff,
            () => widget.calls.setCameraOff(!call.isLocalVideoMuted),
          ),
        round(
          Icons.call_end,
          phase == DirectCallPhase.connected ? l10n.hangUp : l10n.cancel,
          widget.calls.hangUp,
          fill: colors.danger,
          key: const Key('direct_call_hang_up'),
        ),
      ],
    };

    return Material(
      color: colors.floatingSurface,
      elevation: 8,
      shape: context.shapes.rounded(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (video && _renderersReady && phase == DirectCallPhase.connected)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black,
                      child: rtc.RTCVideoView(
                        _remote,
                        objectFit: rtc
                            .RTCVideoViewObjectFit
                            .RTCVideoViewObjectFitContain,
                      ),
                    ),
                  ),
                  if (!call.isLocalVideoMuted)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      width: 96,
                      height: 54,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: rtc.RTCVideoView(
                          _local,
                          mirror: true,
                          objectFit: rtc
                              .RTCVideoViewObjectFit
                              .RTCVideoViewObjectFitCover,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                MxAvatar(
                  name: _name,
                  seed: userId,
                  mxcUri: user.avatarUrl?.toString(),
                  size: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EmojiText(
                        phase == DirectCallPhase.incoming
                            ? l10n.nameCalling(_name)
                            : _name,
                        style: text.channelNameActive.copyWith(
                          color: colors.textHeader,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      EmojiText(
                        status,
                        key: const Key('direct_call_status'),
                        style: text.timestamp.copyWith(color: colors.textMuted),
                      ),
                    ],
                  ),
                ),
                ...buttons,
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fullScreen(
    BuildContext context, {
    required DirectCallPhase phase,
    required String status,
    required User user,
  }) {
    final colors = context.colors;
    final text = context.text;
    final video = call.type == CallType.kVideo;
    final userId = call.remoteUserId ?? call.room.directChatMatrixID ?? '';
    final safe = MediaQuery.paddingOf(context);
    final showVideo =
        video && _renderersReady && phase == DirectCallPhase.connected;

    Widget button(
      Key key,
      IconData icon,
      String label,
      Color fill,
      Color iconColor,
      VoidCallback onTap,
    ) => PhoneCallButton(
      key: key,
      icon: icon,
      label: label,
      tooltip: label,
      fill: fill,
      iconColor: iconColor,
      size: 72,
      onTap: onTap,
    );

    final dark = colors.cardSurface;
    final buttons = switch (phase) {
      DirectCallPhase.incoming => [
        button(
          const Key('direct_call_decline'),
          Icons.call_end,
          l10n.decline,
          colors.danger,
          colors.textHeader,
          widget.calls.decline,
        ),
        // A video call can be taken with the camera or without it.
        if (video)
          button(
            const Key('direct_call_answer_video'),
            Icons.videocam,
            l10n.withVideo,
            colors.textHeader,
            colors.textOnAccent,
            _answering(widget.calls.answer),
          ),
        button(
          const Key('direct_call_answer'),
          Icons.call,
          l10n.accept,
          colors.success,
          colors.textOnAccent,
          _answering(
            video ? widget.calls.answerWithoutCamera : widget.calls.answer,
          ),
        ),
      ],
      DirectCallPhase.ending => const <Widget>[],
      _ => [
        // Listen only: no microphone to switch, as the status line says.
        if (!widget.calls.micUnavailable)
          button(
            const Key('direct_call_mute'),
            call.isMicrophoneMuted ? Icons.mic_off : Icons.mic,
            call.isMicrophoneMuted ? l10n.micMutedLabel : l10n.micLabel,
            call.isMicrophoneMuted ? dark : colors.textHeader,
            call.isMicrophoneMuted ? colors.danger : colors.textOnAccent,
            () => widget.calls.setMuted(!call.isMicrophoneMuted),
          ),
        if (video && widget.calls.canSwitchCamera)
          button(
            const Key('direct_call_camera'),
            call.isLocalVideoMuted ? Icons.videocam_off : Icons.videocam,
            l10n.cameraLabel,
            call.isLocalVideoMuted ? dark : colors.textHeader,
            call.isLocalVideoMuted ? colors.textHeader : colors.textOnAccent,
            () => widget.calls.setCameraOff(!call.isLocalVideoMuted),
          ),
        button(
          const Key('direct_call_hang_up'),
          Icons.call_end,
          phase == DirectCallPhase.connected ? l10n.hangUp : l10n.cancel,
          colors.danger,
          colors.textHeader,
          widget.calls.hangUp,
        ),
      ],
    };

    return Material(
      key: const Key('direct_call_full_screen'),
      color: colors.videoTileBackground,
      child: Stack(
        children: [
          if (showVideo) ...[
            Positioned.fill(
              child: rtc.RTCVideoView(
                _remote,
                objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              ),
            ),
            if (!call.isLocalVideoMuted)
              Positioned(
                right: 16,
                top: safe.top + 16,
                width: 96,
                height: 128,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: rtc.RTCVideoView(
                    _local,
                    mirror: true,
                    objectFit:
                        rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                ),
              ),
          ],
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                safe.top + 56,
                24,
                safe.bottom + 32,
              ),
              child: Column(
                children: [
                  if (!showVideo) ...[
                    MxAvatar(
                      name: _name,
                      seed: userId,
                      mxcUri: user.avatarUrl?.toString(),
                      size: 112,
                    ),
                    const SizedBox(height: 20),
                  ],
                  EmojiText(
                    _name,
                    textAlign: TextAlign.center,
                    style: text.title.copyWith(
                      fontSize: text.sized(24),
                      fontWeight: FontWeight.w700,
                      color: colors.textHeader,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  EmojiText(
                    status,
                    key: const Key('direct_call_status'),
                    style: text.subtitle,
                  ),
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: buttons,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
