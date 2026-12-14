// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../voice_participant.dart';

/// LIVE and CAM next to somebody in a call, from what their Hardline writes
/// into its call membership.
///
/// [unknown] adds a "?" for somebody whose client does not say, where it
/// matters to know that it is not known.
class StreamBadges extends StatelessWidget {
  const StreamBadges({
    super.key,
    required this.participant,
    this.unknown = false,
  });

  final VoiceParticipant participant;
  final bool unknown;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final streams = participant.streams;
    if (streams == null) {
      if (!unknown) return const SizedBox.shrink();
      return const _Badge(
        label: '?',
        tooltip:
            'Uses another app, so Hardline cannot see whether they send video',
        strong: false,
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (participant.isLive)
          _Badge(
            key: const Key('badge_live'),
            label: 'LIVE',
            tooltip: 'Sharing their screen',
            strong: true,
            color: colors.danger,
          ),
        if (participant.hasCamera)
          const _Badge(
            key: Key('badge_cam'),
            label: 'CAM',
            tooltip: 'Camera on',
            strong: false,
          ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    super.key,
    required this.label,
    required this.tooltip,
    required this.strong,
    this.color,
  });

  final String label;
  final String tooltip;
  final bool strong;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: AppTooltip(
        message: tooltip,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          decoration: BoxDecoration(
            color: color ?? colors.listItemSelected,
            borderRadius: BorderRadius.circular(3),
          ),
          child: Text(
            label,
            style: context.text.timestamp.copyWith(
              fontSize: context.text.sized(9.5),
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: strong ? colors.textOnAccent : colors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
