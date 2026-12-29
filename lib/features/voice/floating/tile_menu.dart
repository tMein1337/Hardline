// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../activity/activity_prefs_controller.dart';
import '../../common/context_card.dart';
import '../../people/person_cards.dart';
import '../../phone/phone_layout.dart';
import '../../rooms/widgets/moderation_rows.dart';
import '../call_controller_provider.dart';
import '../call_view_prefs.dart';
import '../live_participant.dart';
import '../stream_bandwidth.dart';
import '../voice_prefs_controller.dart';
import '../widgets/call_person_card.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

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
    final screen = tile.feed?.isScreenShare ?? false;
    final focused = ref.watch(focusedTileProvider) == tile.key;
    final following = ref
        .watch(activityPrefsProvider)
        .isFollowing(person.userId);

    // The provider hands out the same controller all along, so what it holds,
    // like the chosen limit, has to be listened to.
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final devices = [
          for (final p in controller.participants)
            if (p.userId == person.userId) p.deviceId,
        ]..sort();
        final screenAudio = controller.hasScreenAudio(person.userId);
        final personal = controller.personalReceiveLimit(person.userId);

        return ContextCardSurface(
          key: const Key('tile_menu'),
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CallPersonHeader(
                  userId: person.userId,
                  displayName: person.displayName,
                  avatarMxc: person.avatarMxc,
                ),
                if (!person.isLocal) ...[
                  const SizedBox(height: 8),
                  for (final deviceId in devices) ...[
                    CallVolumeRow(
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
                        connected: devices,
                        commit: false,
                      ),
                      onChangeEnd: (v) => notifier.setUserMicVolume(
                        person.userId,
                        deviceId,
                        v,
                        connected: devices,
                      ),
                    ),
                    if (screenAudio)
                      CallVolumeRow(
                        label: l10n.screenShareAudio,
                        value: audio.forDevice(deviceId).screenVolume,
                        enabled: !audio.locallyMuted,
                        onChanged: (v) => notifier.setUserScreenVolume(
                          person.userId,
                          deviceId,
                          v,
                          connected: devices,
                          commit: false,
                        ),
                        onChangeEnd: (v) => notifier.setUserScreenVolume(
                          person.userId,
                          deviceId,
                          v,
                          connected: devices,
                        ),
                      ),
                  ],
                  if (screen && controller.sendsOneScreenQuality(person.userId))
                    Padding(
                      key: const Key('tile_limit_off'),
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                      child: EmojiText(
                        l10n.displaynameTurnedOffLower(person.displayName),
                        style: text.timestamp,
                      ),
                    )
                  else ...[
                    _Limits(
                      label: personal == null
                          ? l10n.receiveVideoUpToDefault
                          : l10n.receiveVideoUp,
                      chips: [
                        for (final limit in ReceiveLimit.values)
                          _Chip(
                            key: Key('tile_limit_${limit.name}'),
                            label: limit.label,
                            selected:
                                controller.receiveLimitFor(person.userId) ==
                                limit,
                            onTap: () => controller.setReceiveLimit(
                              person.userId,
                              limit,
                            ),
                          ),
                      ],
                    ),
                    _Limits(
                      label:
                          controller.personalReceiveFps(person.userId) == null
                          ? l10n.frameRateUpToDefault
                          : l10n.frameRateUpTo,
                      chips: [
                        for (final fps in ReceiveFps.values)
                          _Chip(
                            key: Key('tile_fps_${fps.name}'),
                            label: fps.label,
                            selected:
                                controller.receiveFpsFor(person.userId) == fps,
                            onTap: () =>
                                controller.setReceiveFps(person.userId, fps),
                          ),
                      ],
                    ),
                    if (tile.feed case final feed?)
                      _Bandwidth(
                        key: const Key('tile_bandwidth'),
                        feed: feed,
                        expected: controller.expectedKbpsOf(
                          feed,
                          person.userId,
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
                      onTap: () => ref
                          .read(fullscreenTileProvider.notifier)
                          .set(tile.key),
                    ),
                  ),
                if (!person.isLocal) ...[
                  ContextMenuRow(
                    action: CardAction(
                      key: const Key('tile_mute_for_me'),
                      label: audio.locallyMuted ? l10n.unmuteMe : l10n.muteMe,
                      icon: audio.locallyMuted
                          ? Icons.volume_up
                          : Icons.volume_off,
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
                        label: screen
                            ? l10n.hideScreenOnly
                            : l10n.hideCameraOnly,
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
                      label: following ? l10n.unfollow : l10n.followActivity,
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
                          roomId: roomId,
                        ),
                      ),
                    ),
                  ),
                  ModerationRows(
                    roomId: roomId,
                    userId: person.userId,
                    name: person.displayName,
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
          ),
        );
      },
    );
  }
}

/// One thing to limit: what it is, and the steps to pick from.
class _Limits extends StatelessWidget {
  const _Limits({required this.label, required this.chips});

  final String label;
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
        child: Text(label, style: context.text.timestamp),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Wrap(spacing: 4, runSpacing: 4, children: chips),
      ),
    ],
  );
}

/// What a stream takes now, and the most it takes under the limits above.
class _Bandwidth extends ConsumerStatefulWidget {
  const _Bandwidth({super.key, required this.feed, required this.expected});

  final CallVideoFeed feed;

  /// In kbit/s; null when the sender does not say.
  final int? expected;

  @override
  ConsumerState<_Bandwidth> createState() => _BandwidthState();
}

class _BandwidthState extends ConsumerState<_Bandwidth> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.read(callControllerProvider).receivedKbpsOf(widget.feed);
    final most = widget.expected;
    if (now == null && most == null) return const SizedBox.shrink();
    final style = context.text.timestamp;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
      child: Row(
        children: [
          Text(l10n.bandwidth, style: style),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              most == null
                  ? l10n.mbpsNow(formatMbps(now!))
                  : now == null
                  ? l10n.mbpsUpTo(formatMbps(most))
                  : l10n.mbpsNowOfUpTo(formatMbps(now), formatMbps(most)),
              style: style.copyWith(color: context.colors.textPrimary),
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
