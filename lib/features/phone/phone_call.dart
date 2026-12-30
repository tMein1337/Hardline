// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// A call on a phone: the whole screen while it is open, a green bar over
/// the tabs once it is made small, and a strip under a chat's header.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import '../../core/matrix/group_chats.dart';
import '../../core/platform/browser_media.dart'
    if (dart.library.js_interop) '../../core/platform/browser_media_web.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/util/display_name.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../chat/backgrounds/chat_background.dart';
import '../common/mx_avatar.dart';
import '../common/notice.dart';
import '../settings/settings_screen.dart';
import '../settings/settings_section.dart';
import '../settings/widgets/settings_layout.dart';
import '../voice/call_controller_provider.dart';
import '../voice/call_view_prefs.dart';
import '../voice/call_view_provider.dart';
import '../voice/floating/call_stage.dart'
    show CallEntryView, formatCallDuration, pingColor;
import '../voice/floating/stage_layout.dart';
import '../voice/join_voice_action.dart';
import '../voice/live_participant.dart';
import '../voice/livekit_call_controller.dart';
import '../voice/voice_joinability.dart';
import '../voice/voice_participant.dart';
import '../voice/voice_participants_provider.dart';
import '../voice/voice_prefs_controller.dart';
import '../voice/widgets/mic_blocked_card.dart';
import '../voice/widgets/speaking_ring.dart';
import '../voice/widgets/user_audio_menu.dart';
import '../../l10n/l10n.dart';
import 'phone_chat.dart' show closePhoneChat;
import 'phone_layout.dart';
import 'phone_sheet.dart';
import '../common/emoji_text.dart';

/// Size of a call button on a phone.
const kPhoneCallButton = 56.0;

/// Height of the call bar over the tabs.
const kPhoneCallBarHeight = 58.0;

/// Height of a tile in the call grid while nobody sends video.
const _gridTileHeight = 200.0;

/// Height of the row of small tiles under the large video.
const _stripHeight = 96.0;

/// "4:05 in call" for the bar and the header: from when this client joined.
String _elapsed(LiveKitCallController controller) => formatCallDuration(
  DateTime.now().difference(controller.connectedSince ?? DateTime.now()),
);

/// The people in the call, one per person rather than one per device.
int _peopleCount(LiveKitCallController controller) =>
    controller.participants.map((p) => p.userId).toSet().length;

/// The mic button on a phone: what it shows is whether anything is sent,
/// so a tap while deafened (which mutes too) undeafens rather than switching
/// the microphone on behind a "muted" button.
Future<void> toggleSending(LiveKitCallController controller) =>
    controller.deafened
    ? controller.setDeafened(false)
    : controller.setMicMuted(!controller.micMuted);

/// Makes the call small: the chat closes, the bar over the tabs takes over,
/// and the call goes on. The chat of the call's room opens as a chat from
/// then on, with the strip under its header leading back.
void minimizePhoneCall(WidgetRef ref) {
  ref.read(timelinePreferredProvider.notifier).showTimeline();
  closePhoneChat(ref);
}

/// The call on a phone: the whole screen, its own header, the people in it,
/// and four buttons. Shown where the chat would be, while the chat of the
/// call's room is open.
class PhoneCallStage extends ConsumerStatefulWidget {
  const PhoneCallStage({super.key, required this.roomId});

  final String roomId;

  @override
  ConsumerState<PhoneCallStage> createState() => _PhoneCallStageState();
}

class _PhoneCallStageState extends ConsumerState<PhoneCallStage> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(callControllerProvider);
    final prefs = ref.watch(callViewPrefsProvider);
    final focused = ref.watch(focusedTileProvider);
    final background = ref.watch(roomChatBackgroundProvider(widget.roomId));
    final safe = MediaQuery.paddingOf(context);
    final colors = context.colors;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isInCallFor(widget.roomId)) {
          return const SizedBox.shrink();
        }
        final entries = stageEntries(controller, prefs.hiddenDisplay);
        final Widget body;
        if (controller.showMicBlocked) {
          body = Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: MicBlockedCard(
                onTryAgain: controller.retryMicrophone,
                onListenOnly: controller.listenOnly,
                problem: controller.micProblem,
              ),
            ),
          );
        } else if (entries.isEmpty) {
          body = const SizedBox.shrink();
        } else if (entries.any(_isVideo)) {
          body = _VideoView(
            entries: entries,
            focused: focused,
            roomId: widget.roomId,
            controller: controller,
          );
        } else {
          body = _AudioGrid(entries: entries, roomId: widget.roomId);
        }

        // Black around video, the room's background around everything else.
        // Painted here rather than left to the shell: the stage slides over
        // the chat, which must not show through.
        return Stack(
          key: const Key('phone_call_stage'),
          fit: StackFit.expand,
          children: [
            if (body is _VideoView)
              ColoredBox(color: colors.videoTileBackground)
            else
              RepaintBoundary(
                child: ChatBackdropView(
                  background: background,
                  base: colors.timelineBackground,
                  light: colors.hasDarkText,
                ),
              ),
            Column(
              key: const ValueKey('phone_call_content'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: safe.top),
                NoticeAnchor(
                  child: _Header(roomId: widget.roomId, controller: controller),
                ),
                Expanded(child: body),
                const SizedBox(height: 12),
                PhoneCallControls(controller: controller),
                SizedBox(height: math.max(safe.bottom, 12) + 4),
              ],
            ),
          ],
        );
      },
    );
  }
}

bool _isVideo(StageEntry entry) => switch (entry) {
  LiveEntry(:final tile) => tile.isVideo,
  HiddenEntry() => true,
};

class _Header extends ConsumerWidget {
  const _Header({required this.roomId, required this.controller});

  final String roomId;
  final LiveKitCallController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final text = context.text;
    final room = ref.read(clientProvider).getRoomById(roomId);
    final name = displaySafeName(room?.shownName() ?? '');
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 8),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: l10n.minimizeCall,
            child: Tooltip(
              message: l10n.minimizeCall,
              child: InkResponse(
                key: const Key('phone_call_minimize'),
                radius: kPhoneTouchTarget / 2,
                onTap: () => minimizePhoneCall(ref),
                child: SizedBox.square(
                  dimension: kPhoneTouchTarget,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 30,
                    color: colors.textHeader,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: EmojiText(
                        name,
                        style: text.title.copyWith(
                          fontSize: text.sized(17),
                          fontWeight: FontWeight.w700,
                          color: colors.textHeader,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (room?.encrypted ?? false) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.lock, size: 12, color: colors.success),
                    ],
                  ],
                ),
                Text(
                  l10n.countCallElapsed(
                    _peopleCount(controller),
                    _elapsed(controller),
                  ),
                  style: text.timestamp,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          _ConnectionPill(controller: controller),
        ],
      ),
    );
  }
}

/// How the line to the call server is, in a word: "Good", "Weak", "Bad",
/// or "Connecting…" while there is none. A tap shows the round trip.
class _ConnectionPill extends ConsumerStatefulWidget {
  const _ConnectionPill({required this.controller});

  final LiveKitCallController controller;

  @override
  ConsumerState<_ConnectionPill> createState() => _ConnectionPillState();
}

class _ConnectionPillState extends ConsumerState<_ConnectionPill> {
  Timer? _timer;
  int? _ms;

  @override
  void initState() {
    super.initState();
    unawaited(_sample());
    _timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_sample()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _sample() async {
    final ms = await widget.controller.roundTripMs();
    if (mounted && ms != _ms) setState(() => _ms = ms);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ms = _ms;
    final connected = widget.controller.status == CallStatus.connected;
    // Connected without a figure (none measured yet, or a browser whose
    // statistics carry none): the pill waits rather than say "Connecting…".
    if (connected && ms == null) return const SizedBox.shrink();
    final (String label, Color color) = !connected || ms == null
        ? (l10n.connecting, colors.textMuted)
        : (
            ms <= 150
                ? l10n.connectionGood
                : ms <= 300
                ? l10n.connectionWeak
                : l10n.connectionBad,
            pingColor(ms, colors.voiceConnected, colors.warning, colors.danger),
          );
    return Tooltip(
      message: ms == null ? label : l10n.pingTooltip(ms),
      triggerMode: TooltipTriggerMode.tap,
      child: Container(
        key: const Key('phone_call_connection'),
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: ShapeDecoration(
          color: color.withValues(alpha: 0.14),
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.signal_cellular_alt_rounded, size: 14, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: context.text.timestamp.copyWith(
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Everybody without video: two columns of tall tiles, scrolling once there
/// are more than fit.
class _AudioGrid extends StatelessWidget {
  const _AudioGrid({required this.entries, required this.roomId});

  final List<StageEntry> entries;
  final String roomId;

  @override
  Widget build(BuildContext context) {
    if (entries.length == 1) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: _gridTileHeight,
              child: CallEntryView(
                key: ValueKey(entries.first.key),
                entry: entries.first,
                roomId: roomId,
                large: true,
              ),
            ),
            const SizedBox(height: 12),
            Text(l10n.waitingForOthers, style: context.text.subtitle),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final width = (constraints.maxWidth - 24 - gap) / 2;
        return Center(
          child: SingleChildScrollView(
            key: const Key('phone_call_grid'),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: gap,
              runSpacing: gap,
              alignment: WrapAlignment.center,
              children: [
                for (final entry in entries)
                  SizedBox(
                    width: width,
                    height: _gridTileHeight,
                    child: CallEntryView(
                      key: ValueKey(entry.key),
                      entry: entry,
                      roomId: roomId,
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

/// Somebody sends video: the chosen person, or a video, large; everybody
/// else in a row below it. A tap in the row brings that person up, a tap on
/// the large one lets go again.
class _VideoView extends StatefulWidget {
  const _VideoView({
    required this.entries,
    required this.focused,
    required this.roomId,
    required this.controller,
  });

  final List<StageEntry> entries;
  final String? focused;
  final String roomId;
  final LiveKitCallController controller;

  @override
  State<_VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<_VideoView> {
  bool _twoCameras = false;
  bool? _countedWithCamera;

  /// Whether there is a second camera to switch to. Asked again once the
  /// camera is on: before that, a browser may name only one.
  Future<void> _countCameras() async {
    final on = widget.controller.cameraOn;
    if (_countedWithCamera == on) return;
    _countedWithCamera = on;
    try {
      final cameras = await lk.Hardware.instance.videoInputs();
      if (mounted) setState(() => _twoCameras = cameras.length > 1);
    } catch (_) {
      // No list, no button.
    }
  }

  @override
  Widget build(BuildContext context) {
    unawaited(_countCameras());
    final entries = widget.entries;
    // Only a picture is put large. A tap on someone's avatar, here or
    // earlier in the grid, focuses them without anything to show; their
    // avatar must not later push a camera into the row.
    final main =
        entries
            .where((e) => e.key == widget.focused && _isVideo(e))
            .firstOrNull ??
        entries.where((e) => e.isScreen).firstOrNull ??
        entries.where((e) => _isVideo(e) && !_isOwn(e)).firstOrNull ??
        entries.where(_isVideo).first;
    final others = [
      for (final e in entries)
        if (e.key != main.key) e,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                CallEntryView(
                  key: ValueKey(main.key),
                  entry: main,
                  roomId: widget.roomId,
                  large: true,
                ),
                if (widget.controller.cameraOn && _twoCameras)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: _RoundIcon(
                      key: const Key('phone_call_flip_camera'),
                      icon: Icons.cameraswitch_outlined,
                      label: l10n.switchCamera,
                      onTap: widget.controller.flipCamera,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: _stripHeight,
            child: ListView.separated(
              key: const Key('phone_call_strip'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: others.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => SizedBox(
                width: _stripHeight * 4 / 3,
                child: CallEntryView(
                  key: ValueKey(others[i].key),
                  entry: others[i],
                  roomId: widget.roomId,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  bool _isOwn(StageEntry entry) => switch (entry) {
    LiveEntry(:final tile) => tile.person.isLocal,
    HiddenEntry() => false,
  };
}

/// A 44 px round icon on a dark disc, over video.
class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: Material(
          color: colors.cardSurface,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox.square(
              dimension: kPhoneTouchTarget,
              child: Icon(icon, size: 20, color: colors.textHeader),
            ),
          ),
        ),
      ),
    );
  }
}

/// Mic, Camera, More and Leave: what a phone needs in a call. White means
/// it is being sent; muted is dark with a red symbol; Leave is always red.
/// No Share: phone browsers cannot share a screen.
class PhoneCallControls extends ConsumerWidget {
  const PhoneCallControls({super.key, required this.controller});

  final LiveKitCallController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final sending = !controller.micMuted && !controller.deafened;
    final dark = colors.cardSurface;
    final onWhite = colors.textOnAccent;

    final mic = controller.micBlocked
        ? PhoneCallButton(
            key: const Key('phone_call_mic'),
            icon: Icons.mic_off,
            label: l10n.micBlockedLabel,
            tooltip: l10n.micBlocked,
            fill: dark,
            iconColor: colors.danger,
            dashed: colors.danger,
            onTap: controller.showMicBlockedCard,
          )
        : PhoneCallButton(
            key: const Key('phone_call_mic'),
            icon: sending ? Icons.mic : Icons.mic_off,
            label: sending ? l10n.micLabel : l10n.micMutedLabel,
            tooltip: sending ? l10n.mute : l10n.unmute,
            fill: sending ? colors.textHeader : dark,
            iconColor: sending ? onWhite : colors.danger,
            onTap: () => toggleSending(controller),
          );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        mic,
        PhoneCallButton(
          key: const Key('phone_call_camera'),
          icon: controller.cameraOn ? Icons.videocam : Icons.videocam_off,
          label: l10n.cameraLabel,
          tooltip: controller.cameraOn ? l10n.turnOffCamera : l10n.turnCamera2,
          fill: controller.cameraOn ? colors.textHeader : dark,
          iconColor: controller.cameraOn ? onWhite : colors.textHeader,
          onTap: () => controller.setCameraEnabled(!controller.cameraOn),
        ),
        PhoneCallButton(
          key: const Key('phone_call_more'),
          icon: Icons.more_horiz,
          label: l10n.more,
          tooltip: l10n.more,
          fill: dark,
          iconColor: colors.textHeader,
          onTap: () => showPhoneCallMore(context),
        ),
        PhoneCallButton(
          key: const Key('phone_call_leave'),
          icon: Icons.call_end,
          label: l10n.leave,
          tooltip: l10n.leaveCall,
          fill: colors.danger,
          iconColor: colors.textHeader,
          onTap: controller.leave,
        ),
      ],
    );
  }
}

/// A round call button with its word under it.
class PhoneCallButton extends StatelessWidget {
  const PhoneCallButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.fill,
    required this.iconColor,
    required this.onTap,
    this.size = kPhoneCallButton,
    this.dashed,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final Color fill;
  final Color iconColor;
  final VoidCallback? onTap;
  final double size;

  /// A dashed ring in this colour: something is in the way (a blocked
  /// microphone), not merely switched off.
  final Color? dashed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final circle = Material(
      color: fill,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Icon(icon, size: size * 0.43, color: iconColor),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dashed case final color?)
              CustomPaint(foregroundPainter: _DashedRing(color), child: circle)
            else
              circle,
            const SizedBox(height: 6),
            Text(
              label,
              style: context.text.timestamp.copyWith(
                fontSize: context.text.sized(12),
                fontWeight: FontWeight.w600,
                color: dashed ?? colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedRing extends CustomPainter {
  _DashedRing(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const dashes = 16;
    const stroke = 2.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    const sweep = 2 * math.pi / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * sweep, sweep * 0.55, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedRing oldDelegate) => oldDelegate.color != color;
}

/// The call's sheet behind "More": what is wanted less often than the four
/// buttons.
Future<void> showPhoneCallMore(BuildContext context) => showPhoneSheet<void>(
  context,
  builder: (sheetContext) => _MoreSheet(host: context),
);

class _MoreSheet extends ConsumerWidget {
  const _MoreSheet({required this.host});

  /// The call's context, which outlives the sheet: what the sheet opens
  /// next opens from there.
  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    final prefs = ref.watch(callViewPrefsProvider);
    final colors = context.colors;
    final text = context.text;

    void then(void Function() next) {
      Navigator.of(context).pop();
      // The call's screen may be gone by now (the call ended under the
      // sheet); then there is nothing to open from.
      if (host.mounted) next();
    }

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        // The call ended under the sheet: the sheet goes with it.
        if (!controller.isInCall) {
          // This sheet's own route, once: later rebuilds while it slides
          // away must not take the route under it too.
          final route = ModalRoute.of(context);
          final navigator = Navigator.of(context);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (route == null || !route.isActive) return;
            if (route.isCurrent) {
              navigator.pop();
            } else {
              navigator.removeRoute(route);
            }
          });
          return const SizedBox.shrink();
        }
        return Column(
          key: const Key('phone_call_more_sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.call,
                      style: text.title.copyWith(
                        fontSize: text.sized(17),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('phone_call_more_close'),
                    tooltip: l10n.close,
                    constraints: const BoxConstraints.tightFor(
                      width: kPhoneTouchTarget,
                      height: kPhoneTouchTarget,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, color: colors.textMuted),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingsSwitchTile(
                    key: const Key('phone_call_deafen'),
                    value: controller.deafened,
                    title: l10n.deafen,
                    onChanged: controller.setDeafened,
                  ),
                  SettingsSwitchTile(
                    key: const Key('phone_call_show_cameras'),
                    value: prefs.showCameras,
                    title: l10n.showOthersCameras,
                    onChanged: (v) => ref
                        .read(callViewPrefsProvider.notifier)
                        .update((p) => p.copyWith(showCameras: v)),
                  ),
                  const SettingsDivider(),
                  // A phone browser cannot share; a desktop browser in a
                  // narrow window, laid out like a phone, can.
                  if (browserCanShareScreen())
                    _SheetLink(
                      key: const Key('phone_call_share'),
                      icon: controller.screenSharing
                          ? Icons.stop_screen_share_outlined
                          : Icons.screen_share_outlined,
                      label: controller.screenSharing
                          ? l10n.stopSharingScreen
                          : l10n.shareScreen,
                      onTap: () {
                        Navigator.of(context).pop();
                        unawaited(
                          controller.screenSharing
                              ? controller.stopAllScreenShares()
                              : controller.startBrowserScreenShare(
                                  withAudio: ref
                                      .read(voicePrefsProvider)
                                      .askAudioWhenSharing,
                                ),
                        );
                      },
                    ),
                  _SheetLink(
                    key: const Key('phone_call_people'),
                    icon: Icons.group_outlined,
                    label: l10n.peopleInCall,
                    onTap: () => then(
                      () => showPhoneSheet<void>(
                        host,
                        builder: (_) => const _PeopleSheet(),
                      ),
                    ),
                  ),
                  _SheetLink(
                    key: const Key('phone_call_settings'),
                    icon: Icons.tune,
                    label: l10n.voiceVideoSettings,
                    onTap: () => then(
                      () => SettingsScreen.open(
                        host,
                        section: SettingsSection.voice,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }
}

class _SheetLink extends StatelessWidget {
  const _SheetLink({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      customBorder: context.shapes.rounded(12),
      child: SizedBox(
        height: 52,
        child: Row(
          children: [
            const SizedBox(width: 8),
            Icon(icon, size: 20, color: colors.textMuted),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: context.text.messageBody.copyWith(
                  color: colors.textHeader,
                ),
              ),
            ),
            Icon(Icons.chevron_right, color: colors.textMuted),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

/// Everybody in the call; a tap on somebody else opens their volume.
class _PeopleSheet extends ConsumerWidget {
  const _PeopleSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    final roomId = controller.roomId;
    // The room's view of who is in the call carries what the volume menu
    // needs; the call's own view, how each of them is muted.
    final members = roomId == null
        ? const <VoiceParticipant>[]
        : ref.watch(voiceParticipantsProvider(roomId)).items;
    final colors = context.colors;
    final text = context.text;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        // One row per person. In the call from two devices, you are you:
        // the local entry wins over your other device's.
        final byUser = <String, LiveParticipant>{};
        for (final p in controller.participants) {
          if (p.isLocal || !(byUser[p.userId]?.isLocal ?? false)) {
            byUser[p.userId] = p;
          }
        }
        final people = byUser.values.toList();
        return Column(
          key: const Key('phone_call_people_sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                l10n.peopleInCall,
                style: text.title.copyWith(
                  fontSize: text.sized(17),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                children: [
                  for (final person in people)
                    InkWell(
                      key: Key('phone_call_person_${person.userId}'),
                      customBorder: context.shapes.rounded(12),
                      onTap: switch (members
                          .where((m) => m.userId == person.userId)
                          .firstOrNull) {
                        final member? when !person.isLocal =>
                          () => showPhoneSheet<void>(
                            context,
                            builder: (_) => UserAudioMenu(
                              participant: member,
                              roomId: roomId!,
                            ),
                          ),
                        _ => null,
                      },
                      child: SizedBox(
                        height: 52,
                        child: Row(
                          children: [
                            const SizedBox(width: 8),
                            SpeakingRing(
                              userId: person.userId,
                              size: 30,
                              child: MxAvatar(
                                name: person.displayName,
                                seed: person.userId,
                                mxcUri: person.avatarMxc,
                                size: 30,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: EmojiText(
                                person.isLocal
                                    ? l10n.you
                                    : displaySafeName(person.displayName),
                                style: text.username.copyWith(
                                  fontSize: text.sized(14),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (person.deafened)
                              Icon(
                                Icons.headset_off,
                                size: 16,
                                color: colors.danger,
                              )
                            else if (person.micMuted)
                              Icon(
                                Icons.mic_off,
                                size: 16,
                                color: colors.danger,
                              ),
                            const SizedBox(width: 8),
                            if (!person.isLocal)
                              Icon(
                                Icons.chevron_right,
                                color: colors.textMuted,
                              ),
                            const SizedBox(width: 4),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The call, made small: a green bar over the tabs. A tap opens it again;
/// the mic and Leave work from here.
class PhoneCallBar extends ConsumerStatefulWidget {
  const PhoneCallBar({super.key, required this.controller});

  final LiveKitCallController controller;

  @override
  ConsumerState<PhoneCallBar> createState() => _PhoneCallBarState();
}

class _PhoneCallBarState extends ConsumerState<PhoneCallBar> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final roomId = controller.roomId;
    if (roomId == null) return const SizedBox.shrink();
    final colors = context.colors;
    final text = context.text;
    final room = ref.read(clientProvider).getRoomById(roomId);
    final name = displaySafeName(room?.shownName() ?? '');

    return ValueListenableBuilder(
      valueListenable: ref.watch(speakingParticipantsProvider),
      builder: (context, speaking, _) {
        final speaker = controller.participants
            .where((p) => !p.isLocal && speaking.contains(p.userId))
            .firstOrNull;
        return _GreenCard(
          key: const Key('phone_call_bar'),
          height: kPhoneCallBarHeight,
          onTap: () => openCall(ref, roomId),
          child: Row(
            children: [
              const SizedBox(width: 10),
              if (speaker != null)
                SpeakingRing(
                  userId: speaker.userId,
                  size: 30,
                  child: MxAvatar(
                    name: speaker.displayName,
                    seed: speaker.userId,
                    mxcUri: speaker.avatarMxc,
                    size: 30,
                  ),
                )
              else
                Icon(Icons.graphic_eq, size: 22, color: colors.voiceConnected),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    EmojiText(
                      name,
                      style: text.username.copyWith(
                        fontSize: text.sized(14),
                        color: colors.textHeader,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    EmojiText(
                      speaker != null
                          ? l10n.nameIsSpeaking(
                              displaySafeName(speaker.displayName),
                            )
                          : l10n.countCallElapsed(
                              _peopleCount(controller),
                              _elapsed(controller),
                            ),
                      style: text.timestamp,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              _BarMic(controller: controller),
              _BarButton(
                key: const Key('phone_call_bar_leave'),
                icon: Icons.call_end,
                label: l10n.leaveCall,
                fill: colors.danger,
                color: colors.textHeader,
                onTap: controller.leave,
              ),
              const SizedBox(width: 7),
            ],
          ),
        );
      },
    );
  }
}

class _BarMic extends StatelessWidget {
  const _BarMic({required this.controller});

  final LiveKitCallController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ref = ProviderScope.containerOf(context, listen: false);
    if (controller.micBlocked) {
      return _BarButton(
        key: const Key('phone_call_bar_mic'),
        icon: Icons.mic_off,
        label: l10n.micBlocked,
        fill: colors.cardSurface,
        color: colors.danger,
        onTap: () {
          controller.showMicBlockedCard();
          final roomId = controller.roomId;
          if (roomId == null) return;
          ref.read(timelinePreferredProvider.notifier).showCall();
          openRoomIn(ref, roomId);
        },
      );
    }
    final sending = !controller.micMuted && !controller.deafened;
    return _BarButton(
      key: const Key('phone_call_bar_mic'),
      icon: sending ? Icons.mic : Icons.mic_off,
      label: sending ? l10n.mute : l10n.unmute,
      fill: sending ? colors.textHeader : colors.cardSurface,
      color: sending ? colors.textOnAccent : colors.danger,
      onTap: () => toggleSending(controller),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.fill,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color fill;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Semantics(
        button: true,
        label: label,
        child: Tooltip(
          message: label,
          child: Material(
            color: fill,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox.square(
                dimension: kPhoneTouchTarget,
                child: Icon(icon, size: 20, color: color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A card with the green edge of a running call.
class _GreenCard extends StatelessWidget {
  const _GreenCard({
    super.key,
    required this.height,
    required this.child,
    this.onTap,
  });

  final double height;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = context.shapes.cardRadius.clamp(12.0, 24.0).toDouble();
    final shape = context.shapes.rounded(
      radius,
      BorderSide(color: colors.voiceConnected, width: 1.5),
    );
    return Material(
      color: Color.alphaBlend(
        colors.voiceConnected.withValues(alpha: 0.12),
        colors.floatingSurface,
      ),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(height: height, child: child),
      ),
    );
  }
}

/// Under a chat's header on a phone, while a call goes on: this room's
/// call, with Join or Open, or the call you are in elsewhere, with a way back
/// to it. Nothing while there is neither.
class PhoneCallStrip extends ConsumerWidget {
  const PhoneCallStrip({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(callControllerProvider);
    final people = ref.watch(voiceParticipantsProvider(roomId)).items;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final colors = context.colors;
        final text = context.text;
        final mine = controller.isInCallFor(roomId);
        // In a call elsewhere: the way back to it, and below it this room's
        // own call, if there is one, so it can still be joined from here.
        final elsewhere = controller.isInCall && !mine
            ? Padding(
                padding: const EdgeInsets.only(top: 8),
                child: PhoneCallBar(controller: controller),
              )
            : null;
        if (people.isEmpty && !mine) {
          return elsewhere ?? const SizedBox.shrink();
        }

        final names = people
            .take(3)
            .map((p) => displaySafeName(p.displayName))
            .join(', ');
        final more = people.length - math.min(people.length, 3);
        final room = ref.read(clientProvider).getRoomById(roomId);
        final joinability = room == null
            ? VoiceJoinability.notJoined
            : joinabilityOf(room);

        final strip = Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _GreenCard(
            key: const Key('phone_call_room_strip'),
            height: 62,
            onTap: mine ? () => openCall(ref, roomId) : null,
            child: Row(
              children: [
                const SizedBox(width: 12),
                SizedBox(
                  width: people.isEmpty
                      ? 0
                      : 26.0 + 16 * (math.min(people.length, 3) - 1),
                  height: 30,
                  child: Stack(
                    children: [
                      for (final (i, p) in people.take(3).indexed)
                        Positioned(
                          left: 16.0 * i,
                          top: 2,
                          child: MxAvatar(
                            name: p.displayName,
                            seed: p.userId,
                            mxcUri: p.avatarMxc,
                            size: 26,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _EverySecond(
                        // Only the call you are in has a running time.
                        enabled: mine,
                        builder: (context) => Text(
                          mine
                              ? l10n.countCallElapsed(
                                  _peopleCount(controller),
                                  _elapsed(controller),
                                )
                              : l10n.callInProgress,
                          style: text.username.copyWith(
                            fontSize: text.sized(14),
                            color: colors.textHeader,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (names.isNotEmpty)
                        EmojiText(
                          [names, if (more > 0) '+$more'].join(' '),
                          style: text.timestamp,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: kPhoneTouchTarget,
                  child: FilledButton(
                    key: Key(mine ? 'phone_call_open' : 'phone_call_join'),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.voiceConnected,
                      foregroundColor: colors.textOnAccent,
                      shape: context.shapes.rounded(12),
                    ),
                    onPressed: mine
                        ? () => openCall(ref, roomId)
                        : () => joinVoiceCall(context, roomId, joinability),
                    child: Text(mine ? l10n.open : l10n.join),
                  ),
                ),
                const SizedBox(width: 9),
              ],
            ),
          ),
        );
        if (elsewhere == null) return strip;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [elsewhere, strip],
        );
      },
    );
  }
}

/// Builds [builder] again once a second while [enabled], for a running
/// call time in a widget that otherwise rebuilds only on change.
class _EverySecond extends StatefulWidget {
  const _EverySecond({required this.enabled, required this.builder});

  final bool enabled;
  final WidgetBuilder builder;

  @override
  State<_EverySecond> createState() => _EverySecondState();
}

class _EverySecondState extends State<_EverySecond> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_EverySecond oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.enabled && _clock == null) {
      _clock = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!widget.enabled) {
      _clock?.cancel();
      _clock = null;
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
