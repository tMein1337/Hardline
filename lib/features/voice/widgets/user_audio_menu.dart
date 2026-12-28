// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/browser_media.dart'
    if (dart.library.js_interop) '../../../core/platform/browser_media_web.dart';
import '../../activity/activity_prefs_controller.dart';
import '../../common/context_card.dart';
import '../../people/person_cards.dart';
import '../../rooms/widgets/moderation_rows.dart';
import '../call_controller_provider.dart';
import '../voice_participant.dart';
import '../voice_prefs_controller.dart';
import 'call_person_card.dart';
import '../../../l10n/l10n.dart';

/// The right-click card on somebody listed under a call in the room list, at
/// the mouse: how loud they are, just for you.
///
/// Nothing about the volumes is sent anywhere. Turning someone down is a
/// property of your playback, and the homeserver never learns about it.
///
/// Your own row has no volume, since you never hear yourself. It offers your
/// microphone and your headphones instead, while you are in that call.
class UserAudioMenu extends ConsumerWidget {
  const UserAudioMenu({
    super.key,
    required this.participant,
    required this.roomId,
  });

  final VoiceParticipant participant;

  /// The room whose call the person is listed under.
  final String roomId;

  static Future<void> show(
    BuildContext context,
    VoiceParticipant participant, {
    required String roomId,
  }) => showContextCard<void>(
    context,
    width: 290,
    builder: (_) => UserAudioMenu(participant: participant, roomId: roomId),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Opens the profile card once this one has closed. Not the row's context:
    // the row is gone when the person leaves the call in the meantime.
    final host = Navigator.of(context, rootNavigator: true).context;
    return ContextCardSurface(
      key: const Key('user_audio_menu'),
      padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CallPersonHeader(
              userId: participant.userId,
              displayName: participant.displayName,
              avatarMxc: participant.avatarMxc,
            ),
            if (participant.isSelf) ...[
              _OwnControls(roomId: roomId),
              // Your other device in the call can be muted here, from its tile.
              if (ref
                  .watch(voicePrefsProvider)
                  .forUser(participant.userId)
                  .locallyMuted)
                _MuteForMe(userId: participant.userId),
            ] else
              ..._othersControls(ref),
            ContextMenuRow(
              action: CardAction(
                key: const Key('user_audio_profile'),
                label: l10n.profile,
                icon: Icons.person_outline,
                onTap: () => showProfileCard(
                  host,
                  PersonRef(
                    userId: participant.userId,
                    displayName: participant.displayName,
                    avatarMxc: participant.avatarMxc,
                    roomId: roomId,
                  ),
                ),
              ),
            ),
            ModerationRows(
              roomId: roomId,
              userId: participant.userId,
              name: participant.displayName,
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _othersControls(WidgetRef ref) {
    final userId = participant.userId;
    final audio = ref.watch(voicePrefsProvider).forUser(userId);
    final notifier = ref.read(voicePrefsProvider.notifier);
    final call = ref.watch(callControllerProvider);
    final screenAudio = call.hasScreenAudio(userId);
    final devices = participant.deviceIds;
    // Asked when a slider moves: the person may have joined with another
    // device since the card opened, and may be in a call elsewhere too.
    Set<String> connected() => {
      ...devices,
      for (final live in call.participants)
        if (live.userId == userId) live.deviceId,
    };

    return [
      // Not where the browser keeps every voice at full volume (iPhone and
      // iPad): muting for me below still works there.
      if (browserCanSetVolume()) ...[
        const SizedBox(height: 8),
        for (final deviceId in devices) ...[
          CallVolumeRow(
            key: Key('user_volume_$deviceId'),
            // Named only when there is more than one: somebody connected
            // twice has two microphones that need different gains.
            label: devices.length > 1
                ? l10n.voiceDeviceId(deviceId)
                : l10n.voice2,
            value: audio.forDevice(deviceId).micVolume,
            enabled: !audio.locallyMuted,
            // Live while dragging, written once on release: the audio has to
            // follow the thumb, but the preferences must not be hit at 60Hz.
            onChanged: (v) => notifier.setUserMicVolume(
              userId,
              deviceId,
              v,
              connected: connected(),
              commit: false,
            ),
            onChangeEnd: (v) => notifier.setUserMicVolume(
              userId,
              deviceId,
              v,
              connected: connected(),
            ),
          ),
          if (screenAudio)
            CallVolumeRow(
              label: l10n.screenShareAudio,
              value: audio.forDevice(deviceId).screenVolume,
              enabled: !audio.locallyMuted,
              onChanged: (v) => notifier.setUserScreenVolume(
                userId,
                deviceId,
                v,
                connected: connected(),
                commit: false,
              ),
              onChangeEnd: (v) => notifier.setUserScreenVolume(
                userId,
                deviceId,
                v,
                connected: connected(),
              ),
            ),
        ],
        const SizedBox(height: 4),
      ],
      const ContextDivider(),
      _MuteForMe(userId: userId),
      ContextMenuRow(
        action: CardAction(
          key: const Key('user_audio_follow'),
          label: ref.watch(activityPrefsProvider).isFollowing(userId)
              ? l10n.unfollow
              : l10n.followActivity,
          icon: Icons.notifications_none,
          onTap: () =>
              ref.read(activityPrefsProvider.notifier).toggleFollow(userId),
        ),
      ),
    ];
  }
}

/// Your own microphone and headphones, while you are in the call.
class _OwnControls extends ConsumerWidget {
  const _OwnControls({required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final muted = controller.micMuted || controller.micBlocked;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 4),
            const ContextDivider(),
            if (controller.isInCallFor(roomId)) ...[
              ContextMenuRow(
                action: CardAction(
                  key: const Key('user_audio_own_mic'),
                  label: muted ? l10n.unmute : l10n.mute,
                  icon: muted ? Icons.mic : Icons.mic_off,
                  onTap: controller.micBlocked
                      ? controller.showMicBlockedCard
                      : () => controller.setMicMuted(!controller.micMuted),
                ),
              ),
              ContextMenuRow(
                action: CardAction(
                  key: const Key('user_audio_own_deafen'),
                  label: controller.deafened ? l10n.undeafen : l10n.deafen,
                  icon: controller.deafened ? Icons.headset : Icons.headset_off,
                  onTap: () => controller.setDeafened(!controller.deafened),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Silences somebody for you only, or lets you hear them again.
class _MuteForMe extends ConsumerWidget {
  const _MuteForMe({required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final muted = ref.watch(voicePrefsProvider).forUser(userId).locallyMuted;
    final notifier = ref.read(voicePrefsProvider.notifier);
    return ContextMenuRow(
      action: CardAction(
        key: const Key('user_audio_mute'),
        label: muted ? l10n.unmuteMe : l10n.muteMe,
        icon: muted ? Icons.volume_up : Icons.volume_off,
        onTap: () => notifier.setUserLocallyMuted(userId, !muted),
      ),
    );
  }
}
