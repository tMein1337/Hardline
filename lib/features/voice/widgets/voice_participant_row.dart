// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../common/app_tooltip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../call_controller_provider.dart';
import '../voice_participant.dart';
import '../voice_prefs_controller.dart';
import 'speaking_ring.dart';
import 'user_audio_menu.dart';
import 'stream_badges.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// One person inside a channel's voice call, drawn under the channel row.
///
/// Indented past the channel's `#` glyph so the nesting reads at a glance, the
/// way call members are listed beneath the room they are in.
class VoiceParticipantRow extends ConsumerWidget {
  const VoiceParticipantRow({
    super.key,
    required this.roomId,
    required this.participant,
  });

  /// The channel this row is listed under.
  ///
  /// Only the speaking ring needs it, and only to refuse to light up for a
  /// call other than the one we joined.
  final String roomId;

  final VoiceParticipant participant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final metrics = context.metrics;
    final audio = ref.watch(voicePrefsProvider).forUser(participant.userId);

    return Hoverable(
      cursor: SystemMouseCursors.basic,
      builder: (context, hovered) {
        return GestureDetector(
          // Right-click opens per-user volume. Left-click is
          // deliberately left free — the row is not a navigation target.
          // Audio on right-click, because that is what somebody in a call reaches
          // for: the slider that turns this person down. Their profile is one
          // click further in, from the menu itself — see `UserAudioMenu`.
          onSecondaryTap: () =>
              UserAudioMenu.show(context, participant, roomId: roomId),
          child: Padding(
            // Extra left inset over RoomListTile's 8, so the row sits under the
            // channel name rather than under its icon.
            padding: const EdgeInsets.only(
              left: 30,
              right: 8,
              top: 1,
              bottom: 1,
            ),
            child: Container(
              height: 32,
              decoration: BoxDecoration(
                color: hovered
                    ? colors.voiceParticipantRowHover
                    : colors.voiceParticipantRow,
                borderRadius: BorderRadius.circular(metrics.rowRadius),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Opacity(
                    // Someone silenced locally reads as dimmed rather than
                    // hidden: they are still in the channel, you just cannot
                    // hear them.
                    //
                    // The ring dims with them rather than staying bright. It is
                    // still perfectly legible at this opacity, and the two
                    // facts belong together: they are talking, and you have
                    // chosen not to hear it.
                    opacity: audio.locallyMuted ? 0.45 : 1,
                    child: SpeakingRing(
                      userId: participant.userId,
                      // Scoped to this channel: somebody in two calls at once
                      // is listed under both, and only the one we joined can
                      // say whether they are talking.
                      roomId: roomId,
                      size: 22,
                      child: MxAvatar(
                        name: participant.displayName,
                        seed: participant.userId,
                        mxcUri: participant.avatarMxc,
                        size: 22,
                      ),
                    ),
                  ),
                  // 6 rather than 8: the ring reserves 2px of its own on each
                  // side, so the optical gap to the name is unchanged from
                  // before there was a ring.
                  const SizedBox(width: 6),
                  Expanded(
                    child: EmojiText(
                      participant.displayName,
                      // As large as the channel names around it.
                      style: context.text.subtitle.copyWith(
                        fontSize: context.text.sized(15),
                        color: audio.locallyMuted
                            ? colors.textFaint
                            : colors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  _AudioStateBadge(roomId: roomId, participant: participant),
                  // Locally muted, i.e. our own choice — distinct from the
                  // person having muted their own microphone, above.
                  if (audio.locallyMuted) ...[
                    const SizedBox(width: 4),
                    AppTooltip(
                      // Spelling out whose decision this was: "they muted
                      // themselves" is a different fact.
                      message: l10n.mutedOnly,
                      child: Icon(
                        Icons.volume_off,
                        size: 15,
                        color: colors.voiceMutedIcon,
                      ),
                    ),
                  ],
                  _ScreenShareBadge(roomId: roomId, userId: participant.userId),
                  // What they send, from their membership: seen without
                  // joining. Inside the call the grid says it already.
                  if (!ref.watch(callControllerProvider).isInCallFor(roomId))
                    StreamBadges(participant: participant),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Their own audio state: headphones off, or else microphone off.
///
/// Only one of the two, because deafening switches the microphone off too.
///
/// In the call we are in, LiveKit says who is muted, whatever client they use.
/// For any other call there is only what Hardline puts on the membership; see
/// `kMutedKey` and `kDeafenedKey`.
class _AudioStateBadge extends ConsumerWidget {
  const _AudioStateBadge({required this.roomId, required this.participant});

  final String roomId;
  final VoiceParticipant participant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final inCall = controller.isInCallFor(roomId);
        // Our own from the switch itself: the membership only follows it.
        final deafened = inCall && participant.isSelf
            ? controller.deafened
            : participant.deafened;
        final muted =
            (inCall ? controller.isMicMuted(participant.userId) : null) ??
            participant.muted;
        if (!deafened && !muted) return const SizedBox.shrink();

        final colors = context.colors;
        return Padding(
          padding: const EdgeInsets.only(left: 4),
          child: AppTooltip(
            message: deafened
                ? l10n.deafenedTheyCannotHear
                : l10n.micMutedLabel,
            child: Icon(
              deafened ? Icons.headset_off : Icons.mic_off,
              size: 15,
              color: deafened
                  ? colors.voiceDeafenedIcon
                  : colors.voiceMutedIcon,
            ),
          ),
        );
      },
    );
  }
}

/// The "sharing their screen" badge, for the call we are actually in.
///
/// Its own widget because the fact lives on a `ChangeNotifier` rather than in
/// provider state — the same reason `voice_activity_row.dart` reads
/// `isInCallFor` through a listenable. Scoping the rebuild to the badge keeps
/// LiveKit's event rate out of the row, and out of the sidebar behind it.
///
/// Draws nothing for a call we have not joined. That is not a gap to fill
/// later: a screen share is a LiveKit publication and nothing about it reaches
/// Matrix room state, so from outside the call there is nothing to know.
class _ScreenShareBadge extends ConsumerWidget {
  const _ScreenShareBadge({required this.roomId, required this.userId});

  final String roomId;
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isInCallFor(roomId) ||
            !controller.isScreenSharing(userId)) {
          return const SizedBox.shrink();
        }

        return Padding(
          padding: const EdgeInsets.only(left: 4),
          child: AppTooltip(
            message: l10n.sharingTheirScreen,
            child: Icon(
              Icons.screen_share,
              size: 16,
              color: context.colors.voiceControlIconActive,
            ),
          ),
        );
      },
    );
  }
}
