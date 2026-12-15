// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import 'voice_message_content.dart';
import 'voice_playback.dart';
import 'waveform_bars.dart';
import '../../../l10n/l10n.dart';

/// The widest a voice message gets in the timeline.
const kVoiceMessageMaxWidth = 360.0;

/// A voice message in the timeline: play button, waveform, time and speed.
class VoiceMessageView extends ConsumerWidget {
  const VoiceMessageView({
    super.key,
    required this.event,
    required this.isPending,
  });

  final Event event;

  /// Still uploading: drawn, but not playable yet.
  final bool isPending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(voicePlaybackProvider);
    final colors = context.colors;
    final shapes = context.shapes;
    final waveform = voiceWaveformOf(event.content);
    final duration = voiceDurationOf(event.content);
    final shape = shapes.floating
        ? shapes.rounded(
            shapes.rowRadius + 4,
            BorderSide(color: colors.attachmentCardBorder),
          )
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colors.attachmentCardBorder),
          );

    return ListenableBuilder(
      listenable: playback,
      builder: (context, _) {
        final id = event.eventId;
        final phase = playback.phaseOf(id);
        final position = playback.positionOf(id);
        final error = playback.errorOf(id);
        final active =
            phase == VoicePlaybackPhase.playing ||
            phase == VoicePlaybackPhase.paused;
        final total = duration ?? Duration.zero;
        final progress = active && total > Duration.zero
            ? position.inMicroseconds / total.inMicroseconds
            : 0.0;
        // Counts down while playing, as Element does; shows the length
        // otherwise.
        final shown = active && total > position ? total - position : total;

        return Container(
          key: Key('voice_message_$id'),
          constraints: const BoxConstraints(
            minWidth: 240,
            maxWidth: kVoiceMessageMaxWidth,
          ),
          padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
          decoration: ShapeDecoration(
            color: colors.attachmentCard,
            shape: shape,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PlayButton(
                key: Key('voice_play_$id'),
                phase: isPending ? null : phase,
                onPressed: isPending
                    ? null
                    : () => unawaited(playback.toggle(event)),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: kVoiceMessageMaxWidth,
                      child: WaveformBars(
                        samples: waveform,
                        progress: progress,
                        playedColor: colors.accent,
                        restColor: colors.textFaint,
                      ),
                    ),
                    if (error != null)
                      Text(
                        error,
                        style: context.text.timestamp.copyWith(
                          color: colors.danger,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                duration == null && !active
                    ? '–:––'
                    : formatVoiceDuration(shown),
                style: context.text.timestamp.copyWith(
                  color: colors.textMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (active) ...[
                const SizedBox(width: 6),
                _RateChip(rate: playback.rate, onPressed: playback.cycleRate),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({super.key, required this.phase, required this.onPressed});

  /// Null while the message is still uploading.
  final VoicePlaybackPhase? phase;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final playing = phase == VoicePlaybackPhase.playing;
    final loading = phase == VoicePlaybackPhase.loading;
    final enabled = onPressed != null;
    return AppTooltip(
      message: playing ? l10n.pause : l10n.play,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: enabled ? colors.accent : colors.listItemHover,
            ),
            child: loading
                ? Padding(
                    padding: const EdgeInsets.all(10),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.textOnAccent,
                    ),
                  )
                : Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 22,
                    color: enabled ? colors.textOnAccent : colors.textFaint,
                  ),
          ),
        ),
      ),
    );
  }
}

class _RateChip extends StatelessWidget {
  const _RateChip({required this.rate, required this.onPressed});

  final double rate;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = rate == rate.roundToDouble() ? '${rate.round()}×' : '$rate×';
    return AppTooltip(
      message: l10n.playbackSpeed,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const Key('voice_rate'),
          onTap: onPressed,
          customBorder: context.shapes.rounded(6),
          hoverColor: colors.listItemHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              label,
              style: context.text.timestamp.copyWith(
                color: colors.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
