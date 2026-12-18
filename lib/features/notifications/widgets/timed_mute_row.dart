// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../phone/phone_layout.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../notification_rules.dart';
import '../timed_mute.dart';

/// Under a room's notification level: "Mute for 1 h · 8 h · Until tomorrow",
/// or, while muted, until when and a way to end it now.
///
/// Nothing for a room that is off for good: there is nothing to mute.
/// [host] is where a failure is reported, should this sit in a card that
/// closes.
class TimedMuteRow extends ConsumerWidget {
  const TimedMuteRow({super.key, required this.roomId, required this.host});

  final String roomId;
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mute = ref.watch(timedMuteProvider(roomId));
    final level = ref.watch(roomNotifyLevelProvider(roomId));
    if (mute == null && level == RoomNotifyLevel.off) {
      return const SizedBox.shrink();
    }
    final mutes = ref.read(timedMutesProvider);

    void run(Future<void> Function() change) {
      final messenger = ScaffoldMessenger.maybeOf(host);
      change().catchError((Object error) {
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.couldNotChangeNotifications(error))),
        );
      });
    }

    final label = mute == null
        ? l10n.muteFor
        : l10n.mutedUntil(formatMuteEnd(mute.until, ref.read(clockProvider)()));
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, right: 2),
            child: Text(
              label,
              key: const Key('timed_mute_label'),
              style: context.text.timestamp.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ),
          if (mute == null)
            for (final duration in MuteDuration.values)
              _Pill(
                key: Key('timed_mute_${duration.name}'),
                label: duration.label,
                onTap: () => run(() => mutes.mute(roomId, duration)),
              )
          else
            _Pill(
              key: const Key('timed_mute_end'),
              label: l10n.timedMuteEnd,
              onTap: () => run(() => mutes.unmute(roomId)),
            ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: isPhoneLayout(context) ? kPhoneTouchTarget : 24,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: hovered
              ? Color.alphaBlend(
                  colors.textHeader.withValues(alpha: 0.08),
                  colors.inputBackgroundAlt,
                )
              : colors.inputBackgroundAlt,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: context.text.buttonLabel.copyWith(
            fontSize: context.text.sized(12),
            fontWeight: FontWeight.w600,
            color: hovered ? colors.textHeader : colors.textPrimary,
          ),
        ),
      ),
    );
  }
}
