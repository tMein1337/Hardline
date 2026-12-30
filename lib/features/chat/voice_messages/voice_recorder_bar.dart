// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import 'voice_message_content.dart';
import 'voice_recording.dart';
import '../../../l10n/l10n.dart';

/// Takes the place of the composer's input row while a voice message is
/// recorded: discard, a pulsing dot with the time, and send.
///
/// Sending stops the recording and sends it in one step, as in Element. There
/// is no separate stop-and-listen step: a voice message that came out wrong is
/// discarded and recorded again.
class VoiceRecorderBar extends StatelessWidget {
  const VoiceRecorderBar({
    super.key,
    required this.recording,
    required this.onSend,
    this.sendButton,
    this.kept,
    this.onDiscardKept,
  });

  final VoiceRecording recording;
  final VoidCallback onSend;

  /// The composer's own send button, so the row ends the way it always does;
  /// a plain icon button when null.
  final Widget Function(VoidCallback? onPressed)? sendButton;

  /// A recording that has ended and waits here for send or discard.
  final VoiceDraft? kept;
  final VoidCallback? onDiscardKept;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: recording,
    builder: (context, _) {
      final colors = context.colors;
      final small = context.text.timestamp;
      final phase = recording.phase;
      final failed = phase == VoiceRecordingPhase.failed;
      final canSend = kept != null || phase == VoiceRecordingPhase.recording;

      return Row(
        key: const Key('voice_recorder_bar'),
        spacing: 6,
        children: [
          _BarButton(
            key: const Key('voice_discard'),
            icon: failed ? Icons.close : Icons.delete_outline,
            tooltip: failed ? l10n.close : l10n.discard,
            onPressed: failed
                ? recording.dismissError
                : kept != null
                ? onDiscardKept
                : recording.cancel,
          ),
          const SizedBox(width: 4),
          if (failed) ...[
            Icon(Icons.mic_off_outlined, size: 16, color: colors.danger),
            Expanded(
              child: Text(
                recording.error ?? l10n.couldNotRecord,
                style: small.copyWith(color: colors.danger),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ] else ...[
            _RecordingDot(active: phase == VoiceRecordingPhase.recording),
            Text(
              formatVoiceDuration(kept?.duration ?? recording.elapsed),
              key: const Key('voice_elapsed'),
              style: context.text.inputText.copyWith(
                color: colors.textHeader,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: Text(
                kept != null
                    ? l10n.voiceMessageNotSent
                    : phase == VoiceRecordingPhase.stopping
                    ? l10n.sending
                    : l10n.recordingVoiceMessage,
                style: small.copyWith(color: colors.textMuted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          if (!failed)
            sendButton?.call(canSend ? onSend : null) ??
                IconButton(
                  key: const Key('voice_send'),
                  onPressed: canSend ? onSend : null,
                  iconSize: 20,
                  color: colors.textMuted,
                  tooltip: l10n.sendVoiceMessage,
                  icon: const Icon(Icons.send),
                ),
        ],
      );
    },
  );
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          customBorder: context.shapes.rounded(10),
          hoverColor: colors.listItemHover,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, size: 18, color: colors.textMuted),
          ),
        ),
      ),
    );
  }
}

/// A red dot that breathes while the microphone is open.
class _RecordingDot extends StatefulWidget {
  const _RecordingDot({required this.active});

  final bool active;

  @override
  State<_RecordingDot> createState() => _RecordingDotState();
}

class _RecordingDotState extends State<_RecordingDot>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_RecordingDot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.active && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.active) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 1.0, end: 0.35).animate(_pulse),
    child: Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: context.colors.danger,
      ),
    ),
  );
}
