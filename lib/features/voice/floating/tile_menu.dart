// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../activity/activity_prefs_controller.dart';
import '../../common/context_card.dart';
import '../../common/mx_avatar.dart';
import '../../people/person_cards.dart';
import '../../phone/phone_layout.dart';
import '../call_controller_provider.dart';
import '../call_view_prefs.dart';
import '../live_participant.dart';
import '../voice_prefs_controller.dart';
import '../voice_prefs_state.dart';
import '../../../l10n/l10n.dart';

/// The right-click card on a call tile, at the mouse: volume right there
/// instead of in a dialog, what to receive, and the view actions.
Future<void> showTileMenu(
  BuildContext context, {
  required CallTile tile,
  required String roomId,
  required Offset at,
}) => showContextCard<void>(
  context,
  at: at,
  width: 290,
  builder: (_) => TileMenu(tile: tile, roomId: roomId, host: context),
);

class TileMenu extends ConsumerWidget {
  const TileMenu({
    super.key,
    required this.tile,
    required this.roomId,
    required this.host,
  });

  final CallTile tile;
  final String roomId;

  /// Outlives the card, for the profile card opened from it.
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final person = tile.person;
    final controller = ref.watch(callControllerProvider);
    final audio = ref.watch(voicePrefsProvider).forUser(person.userId);
    final notifier = ref.read(voicePrefsProvider.notifier);
    final text = context.text;
    final colors = context.colors;
    final devices = [
      for (final p in controller.participants)
        if (p.userId == person.userId) p.deviceId,
    ]..sort();
    final screenAudio = controller.hasScreenAudio(person.userId);
    final personal = controller.personalReceiveLimit(person.userId);
    final screen = tile.feed?.isScreenShare ?? false;
    final focused = ref.watch(focusedTileProvider) == tile.key;

    return ContextCardSurface(
      key: const Key('tile_menu'),
      padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                MxAvatar(
                  name: person.displayName,
                  seed: person.userId,
                  mxcUri: person.avatarMxc,
                  size: 30,
                  borderRadius: BorderRadius.circular(15),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        person.displayName,
                        style: text.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        person.userId,
                        style: text.timestamp,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (!person.isLocal) ...[
            const SizedBox(height: 8),
            for (final deviceId in devices) ...[
              _Volume(
                key: Key('tile_volume_$deviceId'),
                label: devices.length > 1
                    ? l10n.voiceDeviceId(deviceId)
                    : l10n.voice2,
                value: audio.forDevice(deviceId).micVolume,
                enabled: !audio.locallyMuted,
                onChanged: (v) => notifier.setUserMicVolume(
                  person.userId,
                  deviceId,
                  v,
                  commit: false,
                ),
                onChangeEnd: (v) =>
                    notifier.setUserMicVolume(person.userId, deviceId, v),
              ),
              if (screenAudio)
                _Volume(
                  label: l10n.screenShareAudio,
                  value: audio.forDevice(deviceId).screenVolume,
                  enabled: !audio.locallyMuted,
                  onChanged: (v) => notifier.setUserScreenVolume(
                    person.userId,
                    deviceId,
                    v,
                    commit: false,
                  ),
                  onChangeEnd: (v) =>
                      notifier.setUserScreenVolume(person.userId, deviceId, v),
                ),
            ],
            if (screen && controller.sendsOneScreenQuality(person.userId))
              Padding(
                key: const Key('tile_limit_off'),
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                child: Text(
                  l10n.displaynameTurnedOffLower(person.displayName),
                  style: text.timestamp,
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                child: Text(
                  personal == null
                      ? l10n.receiveVideoUpToDefault
                      : l10n.receiveVideoUp,
                  style: text.timestamp,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final limit in ReceiveLimit.values)
                      _Chip(
                        key: Key('tile_limit_${limit.name}'),
                        label: limit.label,
                        selected:
                            controller.receiveLimitFor(person.userId) == limit,
                        onTap: () =>
                            controller.setReceiveLimit(person.userId, limit),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 4),
          ],
          const ContextDivider(),
          ContextMenuRow(
            action: CardAction(
              key: const Key('tile_focus'),
              label: focused ? l10n.leaveFocus : l10n.focus,
              icon: Icons.center_focus_strong_outlined,
              onTap: () => ref
                  .read(focusedTileProvider.notifier)
                  .set(focused ? null : tile.key),
            ),
          ),
          // A phone has no full-screen tile: its large one already is.
          if (tile.isVideo && !isPhoneLayout(context))
            ContextMenuRow(
              action: CardAction(
                key: const Key('tile_fullscreen'),
                label: l10n.fullscreen,
                icon: Icons.fullscreen,
                shortcut: 'Double-click',
                onTap: () =>
                    ref.read(fullscreenTileProvider.notifier).set(tile.key),
              ),
            ),
          if (!person.isLocal) ...[
            ContextMenuRow(
              action: CardAction(
                key: const Key('tile_mute_for_me'),
                label: audio.locallyMuted ? l10n.unmuteMe : l10n.muteMe,
                icon: audio.locallyMuted ? Icons.volume_up : Icons.volume_off,
                onTap: () => notifier.setUserLocallyMuted(
                  person.userId,
                  !audio.locallyMuted,
                ),
              ),
            ),
            if (tile.isVideo)
              ContextMenuRow(
                action: CardAction(
                  key: const Key('tile_hide_stream'),
                  label: screen ? l10n.hideScreenOnly : l10n.hideCameraOnly,
                  icon: screen
                      ? Icons.stop_screen_share_outlined
                      : Icons.videocam_off_outlined,
                  onTap: () => controller.setStreamHidden(
                    person.userId,
                    screen: screen,
                    hidden: true,
                  ),
                ),
              ),
            ContextMenuRow(
              action: CardAction(
                label:
                    ref.watch(activityPrefsProvider).isFollowing(person.userId)
                    ? l10n.unfollow
                    : l10n.followActivity,
                icon: Icons.notifications_none,
                onTap: () => ref
                    .read(activityPrefsProvider.notifier)
                    .toggleFollow(person.userId),
              ),
            ),
            ContextMenuRow(
              action: CardAction(
                label: l10n.profile,
                icon: Icons.person_outline,
                onTap: () => showProfileCard(
                  host,
                  PersonRef(
                    userId: person.userId,
                    displayName: person.displayName,
                    avatarMxc: person.avatarMxc,
                  ),
                ),
              ),
            ),
          ],
          if (person.isLocal)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
              child: Text(
                l10n.thisIsYou,
                style: text.timestamp.copyWith(color: colors.textFaint),
              ),
            ),
        ],
      ),
    );
  }
}

class _Volume extends StatelessWidget {
  const _Volume({
    super.key,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: context.text.timestamp,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: value.clamp(0, kMaxVolume),
                max: kMaxVolume,
                activeColor: colors.volumeSliderActive,
                inactiveColor: colors.volumeSliderTrack,
                onChanged: enabled ? onChanged : null,
                onChangeEnd: enabled ? onChangeEnd : null,
              ),
            ),
          ),
          SizedBox(
            width: 40,
            child: Text(
              '${(value * 100).round()}%',
              style: context.text.timestamp,
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      customBorder: context.shapes.row(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: ShapeDecoration(
          color: selected ? colors.cardSelected : colors.listItemHover,
          shape: context.shapes.row(),
        ),
        child: Text(
          label,
          style: context.text.timestamp.copyWith(
            color: selected ? colors.textPrimary : colors.textMuted,
          ),
        ),
      ),
    );
  }
}
