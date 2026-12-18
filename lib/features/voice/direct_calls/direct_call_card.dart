// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import 'direct_calls.dart';
import '../../../l10n/l10n.dart';
import '../calls_available.dart';

/// Puts the one-to-one call over whatever screen is open: ringing, being
/// placed, or going on. Mounted around the shell, as the verification
/// request is.
class DirectCallLayer extends ConsumerWidget {
  const DirectCallLayer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Where calls are missing nothing listens for one: an incoming call does
    // not ring with an Answer button that could not work.
    if (!callsAvailable) return child;
    final calls = ref.watch(directCallsProvider);
    return ListenableBuilder(
      listenable: calls,
      child: child,
      builder: (context, child) {
        final call = calls.call;
        if (call == null) return child!;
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
  const DirectCallCard({super.key, required this.calls, required this.call});

  final DirectCalls calls;
  final CallSession call;

  @override
  State<DirectCallCard> createState() => _DirectCallCardState();
}

class _DirectCallCardState extends State<DirectCallCard> {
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
    if (call.type == CallType.kVideo) _initRenderers();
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
      return displaySafeName(call.room.getLocalizedDisplayname());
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
    }

    final status = switch (phase) {
      DirectCallPhase.incoming => video ? l10n.videoCall : l10n.voiceCall,
      DirectCallPhase.outgoing => l10n.ringing,
      DirectCallPhase.connecting => l10n.connecting,
      DirectCallPhase.connected => _elapsed(
        widget.calls.connectedAt ?? DateTime.now(),
      ),
      DirectCallPhase.ending => l10n.callEnded,
    };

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
          widget.calls.answer,
          fill: colors.success,
          key: const Key('direct_call_answer'),
        ),
      ],
      DirectCallPhase.ending => const <Widget>[],
      _ => [
        round(
          call.isMicrophoneMuted ? Icons.mic_off : Icons.mic,
          call.isMicrophoneMuted ? l10n.unmute : l10n.mute,
          () => widget.calls.setMuted(!call.isMicrophoneMuted),
        ),
        if (video)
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
                      Text(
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
                      Text(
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
}
