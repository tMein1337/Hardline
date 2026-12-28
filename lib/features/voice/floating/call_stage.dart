// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import '../../shell/pane_drag.dart';
import '../../../core/matrix/group_chats.dart';
import '../../../core/platform/browser_media.dart'
    if (dart.library.js_interop) '../../../core/platform/browser_media_web.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/notice.dart';
import '../../common/mx_avatar.dart';
import '../../phone/phone_layout.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/floating/floating_card.dart';
import '../../shell/floating/shell_prefs.dart';
import '../call_controller_provider.dart';
import '../call_grid_layout.dart';
import '../call_view_prefs.dart';
import '../call_view_provider.dart';
import '../live_participant.dart';
import '../livekit_call_controller.dart';
import '../widgets/mic_blocked_card.dart';
import '../widgets/speaking_border.dart';
import '../widgets/speaking_ring.dart';
import '../widgets/voice_status_footer.dart' show shareScreenButton;
import 'side_call.dart' show callInSideCardProvider;
import 'stage_layout.dart';
import 'tile_menu.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// When each call started on this computer, for the clock in the top bar.
final Map<String, DateTime> _callStarts = {};

/// The call, as the floating layouts show it: tiles on the base plate with a
/// top bar and a control bar that get out of the way.
///
/// Both bars come when the pointer moves, anywhere on the stage. They go when
/// it rests, and only when the tiles can use their room — top first, then
/// bottom. Nothing is drawn over a tile: the tiles grow into the room instead.
///
/// The stage has no background of its own: around the tiles shows what the
/// chat has behind it in the same place.
class CallStage extends ConsumerStatefulWidget {
  const CallStage({super.key, required this.roomId, this.onClose, this.onSwap});

  final String roomId;

  /// Set on the second of two chats side by side, as on the chat's header.
  final VoidCallback? onClose;
  final VoidCallback? onSwap;

  @override
  ConsumerState<CallStage> createState() => _CallStageState();
}

class _CallStageState extends ConsumerState<CallStage> {
  bool _moving = true;
  bool _pinTop = false;
  bool _pinControls = false;
  Timer? _rest;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _wake();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _rest?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  void _wake() {
    _rest?.cancel();
    if (!_moving) setState(() => _moving = true);
    _rest = Timer(kBarRest, () {
      if (mounted) setState(() => _moving = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(callControllerProvider);
    final prefs = ref.watch(callViewPrefsProvider);
    final focused = ref.watch(focusedTileProvider);
    final fullscreen = ref.watch(fullscreenTileProvider);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isInCallFor(widget.roomId)) {
          _callStarts.remove(widget.roomId);
          return const SizedBox.shrink();
        }
        final started = _callStarts.putIfAbsent(widget.roomId, DateTime.now);
        final entries = stageEntries(controller, prefs.hiddenDisplay);
        if (entries.isEmpty) return const SizedBox.shrink();

        final full = fullscreen == null
            ? null
            : entries.whereType<LiveEntry>().where((e) => e.key == fullscreen);
        if (full != null && full.isNotEmpty) {
          return _Fullscreen(
            entry: full.first,
            roomId: widget.roomId,
            card: controller.showMicBlocked ? _micBlocked(controller) : null,
          );
        }

        final layout = effectiveLayout(
          prefs.layout,
          hasScreen: entries.any((e) => e.isScreen),
          hasFocus: focused != null && entries.any((e) => e.key == focused),
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            final bars = decideBars(
              size: size,
              count: entries.length,
              layout: layout,
              wantTop:
                  !prefs.hideBars || prefs.alwaysShowTop || _pinTop || _moving,
              wantControls:
                  !prefs.hideBars ||
                  prefs.alwaysShowControls ||
                  _pinControls ||
                  _moving,
            );
            return MouseRegion(
              onHover: (_) => _wake(),
              child: Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    left: kBareEdge,
                    right: kBareEdge,
                    top: bars.top ? kTopBarSpace : kBareEdge,
                    bottom: bars.controls ? kControlBarSpace : kBareEdge,
                    child: CallTiles(
                      entries: entries,
                      layout: layout,
                      focused: focused,
                      roomId: widget.roomId,
                    ),
                  ),
                  _Bar(
                    visible: bars.top,
                    top: true,
                    child: NoticeAnchor(
                      child: _TopBar(
                        roomId: widget.roomId,
                        count: controller.participants
                            .map((p) => p.userId)
                            .toSet()
                            .length,
                        since: started,
                        pinned: prefs.alwaysShowTop ? null : _pinTop,
                        showPin: prefs.pinButtons && prefs.hideBars,
                        onPin: () => setState(() => _pinTop = !_pinTop),
                        onClose: widget.onClose,
                        onSwap: widget.onSwap,
                      ),
                    ),
                  ),
                  if (controller.showMicBlocked) _micBlocked(controller),
                  _Bar(
                    visible: bars.controls,
                    top: false,
                    child: _ControlBar(
                      controller: controller,
                      layout: layout,
                      pinned: prefs.alwaysShowControls ? null : _pinControls,
                      showPin: prefs.pinButtons && prefs.hideBars,
                      onPin: () => setState(() => _pinControls = !_pinControls),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _micBlocked(LiveKitCallController controller) => Positioned(
    left: 0,
    right: 0,
    bottom: kControlBarSpace + 8,
    child: Center(
      child: SizedBox(
        width: 380,
        child: MicBlockedCard(
          onTryAgain: controller.retryMicrophone,
          onListenOnly: controller.listenOnly,
          problem: controller.micProblem,
        ),
      ),
    ),
  );
}

class _Bar extends StatelessWidget {
  const _Bar({required this.visible, required this.top, required this.child});

  final bool visible;
  final bool top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      top: top ? 8 : null,
      bottom: top ? null : 10,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : Offset(0, top ? -0.4 : 0.4),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: top
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: kBareEdge),
                    child: child,
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: kBareEdge),
                    child: Center(
                      // Beside another chat there may be less room than the
                      // buttons take: smaller rather than cut off.
                      child: FittedBox(fit: BoxFit.scaleDown, child: child),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class CallTiles extends StatelessWidget {
  const CallTiles({
    super.key,
    required this.entries,
    required this.layout,
    required this.focused,
    required this.roomId,
  });

  final List<StageEntry> entries;
  final CallLayout layout;
  final String? focused;
  final String roomId;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = constraints.biggest;
        if (layout == CallLayout.focus && entries.length > 1) {
          final main = mainEntry(entries, focused);
          final others = [
            for (final e in entries)
              if (e.key != main.key) e,
          ];
          final stripHeight = focusStripHeight(area);
          final stripTile = Size(stripHeight * 16 / 9, stripHeight);
          return Column(
            children: [
              Expanded(
                child: CallEntryView(
                  key: ValueKey(main.key),
                  entry: main,
                  roomId: roomId,
                  large: true,
                ),
              ),
              const SizedBox(height: kTileGap),
              SizedBox(
                height: stripHeight,
                child: Center(
                  child: ListView.separated(
                    shrinkWrap: true,
                    scrollDirection: Axis.horizontal,
                    itemCount: others.length,
                    separatorBuilder: (_, _) => const SizedBox(width: kTileGap),
                    itemBuilder: (context, i) => SizedBox.fromSize(
                      size: stripTile,
                      child: CallEntryView(
                        key: ValueKey(others[i].key),
                        entry: others[i],
                        roomId: roomId,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        final shape = chooseGrid(entries.length, area, spacing: kTileGap);
        if (shape.isEmpty) return const SizedBox.shrink();
        final rows = <Widget>[];
        for (var row = 0; row < shape.rows; row++) {
          final first = row * shape.columns;
          if (first >= entries.length) break;
          final last = (first + shape.columns).clamp(0, entries.length);
          rows.add(
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = first; i < last; i++) ...[
                  if (i > first) const SizedBox(width: kTileGap),
                  SizedBox.fromSize(
                    size: shape.tile,
                    child: CallEntryView(
                      key: ValueKey(entries[i].key),
                      entry: entries[i],
                      roomId: roomId,
                      large: entries.length == 1,
                    ),
                  ),
                ],
              ],
            ),
          );
        }
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: kTileGap),
              rows[i],
            ],
          ],
        );
      },
    );
  }
}

/// One tile, with click, double click and right click. On a phone a tap on
/// the tile that is already large lets go of it again, and a long press is
/// the right click.
///
/// A click acts at once and never waits to see whether a second one follows;
/// a second click inside the double-click time then counts as a double click
/// on top of it.
class CallEntryView extends ConsumerStatefulWidget {
  const CallEntryView({
    super.key,
    required this.entry,
    required this.roomId,
    this.large = false,
  });

  final StageEntry entry;
  final String roomId;
  final bool large;

  @override
  ConsumerState<CallEntryView> createState() => _CallEntryViewState();
}

class _CallEntryViewState extends ConsumerState<CallEntryView> {
  DateTime? _lastClick;
  bool _hover = false;

  bool _primaryDown = false;
  bool _longPressed = false;

  void _onPointerDown(PointerDownEvent event) {
    _primaryDown = event.buttons == kPrimaryButton;
    _longPressed = false;
    _downAt = event.position;
  }

  /// Where the pointer went down: a finger that moved further than a tap
  /// scrolled the grid or the row, and lifting it is no click.
  Offset? _downAt;

  void _onPointerUp(PointerUpEvent event) {
    if (!_primaryDown) return;
    _primaryDown = false;
    // The finger that opened the menu with a long press lifts here too; it
    // is not also a tap.
    if (_longPressed) {
      _longPressed = false;
      return;
    }
    final downAt = _downAt;
    if (downAt != null &&
        event.kind != PointerDeviceKind.mouse &&
        (event.position - downAt).distance > kTouchSlop) {
      return;
    }
    final now = DateTime.now();
    final window = Duration(
      milliseconds: ref.read(callViewPrefsProvider).doubleClickMs,
    );
    final last = _lastClick;
    // A phone has no full-screen tile: its large one already is.
    if (!isPhoneLayout(context) &&
        last != null &&
        now.difference(last) <= window) {
      _lastClick = null;
      _toggleFullscreen();
      return;
    }
    _lastClick = now;
    final focused = ref.read(focusedTileProvider);
    ref
        .read(focusedTileProvider.notifier)
        .set(
          isPhoneLayout(context) && focused == widget.entry.key
              ? null
              : widget.entry.key,
        );
  }

  void _openMenu(Offset at) {
    if (widget.entry case LiveEntry(:final tile)) {
      unawaited(
        showTileMenu(context, tile: tile, roomId: widget.roomId, at: at),
      );
    }
  }

  void _toggleFullscreen() {
    if (widget.entry is! LiveEntry ||
        !(widget.entry as LiveEntry).tile.isVideo) {
      return;
    }
    final notifier = ref.read(fullscreenTileProvider.notifier);
    notifier.set(
      ref.read(fullscreenTileProvider) == widget.entry.key
          ? null
          : widget.entry.key,
    );
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final radius = context.shapes.cardRadius.clamp(4.0, 16.0).toDouble();
    final body = switch (entry) {
      LiveEntry(:final tile) =>
        tile.isVideo
            ? _VideoBody(tile: tile)
            : _AvatarBody(person: tile.person, large: widget.large),
      HiddenEntry() => _HiddenBody(entry: entry),
    };
    final userId = switch (entry) {
      LiveEntry(:final tile) => tile.person.userId,
      HiddenEntry(:final stream) => stream.userId,
    };

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Listener(
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerUp,
        onPointerCancel: (_) => _primaryDown = false,
        child: GestureDetector(
          onSecondaryTapUp: (details) => _openMenu(details.globalPosition),
          onLongPressStart: isPhoneLayout(context)
              ? (details) {
                  _longPressed = true;
                  _openMenu(details.globalPosition);
                }
              : null,
          child: SpeakingBorder(
            userId: userId,
            roomId: widget.roomId,
            radius: radius,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  body,
                  if (entry case LiveEntry(:final tile))
                    Positioned(
                      top: 8,
                      right: 8,
                      child: AnimatedOpacity(
                        opacity: _hover ? 1 : 0,
                        duration: const Duration(milliseconds: 140),
                        child: IgnorePointer(
                          ignoring: !_hover,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (tile.isVideo) ...[
                                _TileButton(
                                  key: Key('tile_fullscreen_${entry.key}'),
                                  icon: Icons.fullscreen,
                                  tooltip: l10n.fullscreenDoubleClick,
                                  onTap: _toggleFullscreen,
                                ),
                                const SizedBox(width: 4),
                              ],
                              _TileButton(
                                key: Key('tile_focus_${entry.key}'),
                                icon: Icons.view_quilt_outlined,
                                tooltip: l10n.focus,
                                onTap: () => ref
                                    .read(focusedTileProvider.notifier)
                                    .set(entry.key),
                              ),
                              const SizedBox(width: 4),
                              Builder(
                                builder: (context) => _TileButton(
                                  key: Key('tile_more_${entry.key}'),
                                  icon: Icons.more_horiz,
                                  tooltip: l10n.more,
                                  onTap: () {
                                    final box =
                                        context.findRenderObject()!
                                            as RenderBox;
                                    unawaited(
                                      showTileMenu(
                                        context,
                                        tile: tile,
                                        roomId: widget.roomId,
                                        at: box.localToGlobal(
                                          box.size.bottomLeft(Offset.zero),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoBody extends StatelessWidget {
  const _VideoBody({required this.tile});

  final CallTile tile;

  @override
  Widget build(BuildContext context) {
    final feed = tile.feed!;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: context.colors.videoTilePlaceholder),
        // Contain: a stream keeps its own shape; the tile shows the bars.
        lk.VideoTrackRenderer(
          feed.track,
          fit: lk.VideoViewFit.contain,
          mirrorMode: feed.isLocal && !feed.isScreenShare
              ? lk.VideoViewMirrorMode.mirror
              : lk.VideoViewMirrorMode.off,
        ),
        Positioned(
          left: 8,
          bottom: 8,
          child: NameChip(person: tile.person, screen: feed.isScreenShare),
        ),
      ],
    );
  }
}

class _AvatarBody extends StatelessWidget {
  const _AvatarBody({required this.person, required this.large});

  final LiveParticipant person;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.colors.cardSurface.withValues(alpha: 0.55),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final avatar = (constraints.biggest.shortestSide * 0.42).clamp(
            24.0,
            large ? 140.0 : 96.0,
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: SpeakingRing(
                  userId: person.userId,
                  size: avatar,
                  child: MxAvatar(
                    name: person.displayName,
                    seed: person.userId,
                    mxcUri: person.avatarMxc,
                    size: avatar,
                  ),
                ),
              ),
              Positioned(
                left: 8,
                bottom: 8,
                right: 8,
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: NameChip(person: person),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HiddenBody extends ConsumerWidget {
  const _HiddenBody({required this.entry});

  final HiddenEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final what = entry.isScreen ? 'screen' : 'camera';
    return ColoredBox(
      color: colors.videoTilePlaceholder,
      child: Center(
        // Scrolls in a tile too small for it, as in a short side card.
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                entry.isScreen
                    ? Icons.stop_screen_share_outlined
                    : Icons.videocam_off_outlined,
                color: colors.textMuted,
              ),
              const SizedBox(height: 6),
              EmojiText(
                l10n.nameSWhatHidden(entry.name, what),
                style: context.text.timestamp,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              TextButton(
                key: Key('tile_show_${entry.key}'),
                onPressed: () => ref
                    .read(callControllerProvider)
                    .setStreamHidden(
                      entry.stream.userId,
                      screen: entry.isScreen,
                      hidden: false,
                    ),
                child: Text(l10n.showLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The name on a tile, with their mute and deafen state — on your own tile
/// too, so you can see that you are deafened.
class NameChip extends StatelessWidget {
  const NameChip({
    super.key,
    required this.person,
    this.screen = false,
    this.plain = false,
  });

  final LiveParticipant person;
  final bool screen;

  /// Without the dark chip behind it, for an avatar tile.
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (screen) ...[
          Icon(
            Icons.desktop_windows_outlined,
            size: 13,
            color: colors.textHeader,
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: EmojiText(
            person.isLocal
                ? '${person.displayName} (you)'
                : screen
                ? l10n.displaynameSScreen(person.displayName)
                : person.displayName,
            style: text.timestamp.copyWith(
              fontSize: text.sized(12),
              fontWeight: FontWeight.w600,
              color: plain ? colors.textPrimary : colors.textHeader,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (person.deafened) ...[
          const SizedBox(width: 6),
          Icon(Icons.headset_off, size: 13, color: colors.voiceDeafenedIcon),
        ] else if (person.micMuted) ...[
          const SizedBox(width: 6),
          Icon(Icons.mic_off, size: 13, color: colors.voiceMutedIcon),
        ],
      ],
    );
    if (plain) return row;
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: colors.scrim.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(13),
      ),
      child: row,
    );
  }
}

/// A small button over a tile's corner, shown on hover.
class _TileButton extends StatelessWidget {
  const _TileButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTooltip(
      message: tooltip,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: colors.scrim.withValues(alpha: hovered ? 0.8 : 0.62),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 16, color: colors.textHeader),
        ),
      ),
    );
  }
}

/// One stream over the whole call view. Esc or a double click leaves.
class _Fullscreen extends ConsumerStatefulWidget {
  const _Fullscreen({required this.entry, required this.roomId, this.card});

  final LiveEntry entry;
  final String roomId;

  /// Laid over the stream. The keys that leave work from inside it too, but
  /// a double click on it does not leave.
  final Widget? card;

  @override
  ConsumerState<_Fullscreen> createState() => _FullscreenState();
}

class _FullscreenState extends ConsumerState<_Fullscreen> {
  final _focus = FocusNode(debugLabel: l10n.callFullscreen);
  DateTime? _lastClick;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _leave() => ref.read(fullscreenTileProvider.notifier).set(null);

  @override
  Widget build(BuildContext context) {
    final tile = widget.entry.tile;
    final colors = context.colors;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _leave,
        const SingleActivator(LogicalKeyboardKey.keyF): _leave,
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Focus(
            focusNode: _focus,
            autofocus: true,
            child: Listener(
              onPointerUp: (_) {
                final now = DateTime.now();
                final window = Duration(
                  milliseconds: ref.read(callViewPrefsProvider).doubleClickMs,
                );
                if (_lastClick != null &&
                    now.difference(_lastClick!) <= window) {
                  _leave();
                }
                _lastClick = now;
              },
              child: Stack(
                key: const Key('call_fullscreen'),
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: colors.videoTileBackground),
                  lk.VideoTrackRenderer(
                    tile.feed!.track,
                    fit: lk.VideoViewFit.contain,
                    mirrorMode: tile.feed!.isLocal && !tile.feed!.isScreenShare
                        ? lk.VideoViewMirrorMode.mirror
                        : lk.VideoViewMirrorMode.off,
                  ),
                  Positioned(
                    top: 12,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: colors.scrim.withValues(alpha: 0.7),
                          shape: context.shapes.row(),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: EmojiText(
                            l10n.fullscreenLeaveHint(
                              tile.feed!.isScreenShare
                                  ? l10n.displaynameSScreen(
                                      tile.person.displayName,
                                    )
                                  : tile.person.displayName,
                            ),
                            style: context.text.timestamp.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ?widget.card,
        ],
      ),
    );
  }
}

class _TopBar extends ConsumerWidget {
  const _TopBar({
    required this.roomId,
    required this.count,
    required this.since,
    required this.pinned,
    required this.showPin,
    required this.onPin,
    this.onClose,
    this.onSwap,
  });

  final String roomId;
  final int count;
  final DateTime since;

  /// Null when the settings pin it for good.
  final bool? pinned;
  final bool showPin;
  final VoidCallback onPin;
  final VoidCallback? onClose;
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final room = ref.read(clientProvider).getRoomById(roomId);
    final name = displaySafeName(room?.shownName(), fallback: roomId);
    final elapsed = DateTime.now().difference(since);
    final colors = context.colors;
    final text = context.text;
    final sideOpen = ref.watch(sideCardShownProvider);
    final bar = FloatingCard(
      key: const Key('call_top_bar'),
      inCall: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      child: SizedBox(
        height: 44,
        width: double.infinity,
        // Beside another chat the bar can get narrow: the name and the way
        // to close it stay.
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              if (constraints.maxWidth >= 200)
                Icon(
                  Icons.volume_up_outlined,
                  size: 18,
                  color: colors.textMuted,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: EmojiText(
                        name,
                        style: text.username.copyWith(
                          fontSize: text.sized(15),
                          color: colors.textHeader,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (room?.encrypted ?? false) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.lock_outline, size: 13, color: colors.success),
                    ],
                    if (constraints.maxWidth >= 340) ...[
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          l10n.countCallElapsed(
                            count,
                            formatCallDuration(elapsed),
                          ),
                          style: text.timestamp.copyWith(
                            fontSize: text.sized(13),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (constraints.maxWidth >= 440) const _PingChip(),
              const SizedBox(width: 6),
              // The side card is the main window's; a chat window has none.
              if (constraints.maxWidth >= 260 && !ChatWindowScope.of(context))
                _BarIcon(
                  key: const Key('call_top_side_card'),
                  icon: sideOpen
                      ? Icons.view_sidebar
                      : Icons.view_sidebar_outlined,
                  tooltip: l10n.sideCard,
                  selected: sideOpen,
                  onTap: () =>
                      ref.read(shellPrefsProvider.notifier).toggleSideCard(),
                ),
              if (constraints.maxWidth >= 260 && showPin && pinned != null) ...[
                const SizedBox(width: 2),
                _BarIcon(
                  key: const Key('call_top_pin'),
                  icon: pinned! ? Icons.push_pin : Icons.push_pin_outlined,
                  tooltip: pinned! ? l10n.unpinBar : l10n.pinBar,
                  selected: pinned!,
                  onTap: onPin,
                ),
              ],
              if (onSwap case final swap?)
                _BarIcon(
                  key: const Key('split_swap'),
                  icon: Icons.swap_horiz,
                  tooltip: l10n.swapChats,
                  selected: false,
                  onTap: swap,
                ),
              if (onClose case final close?)
                _BarIcon(
                  key: const Key('split_close'),
                  icon: Icons.close,
                  tooltip: l10n.closeSplitChat,
                  selected: false,
                  onTap: close,
                ),
            ],
          ),
        ),
      ),
    );
    if (ChatWindowScope.of(context)) return bar;
    return PaneDraggable(
      data: PaneDragData(
        roomId: roomId,
        name: name,
        icon: paneDragIcon(
          isDirect: room?.isDirectChat ?? false,
          isGroup: room != null && isGroupChat(room),
        ),
        fromSecond: onClose != null,
      ),
      child: bar,
    );
  }
}

/// How long a packet takes to the call server and back, as a chip in the top
/// bar: "24 ms", green while it is good, amber when talk starts to lag, red
/// when it does. Hidden until WebRTC has measured a round trip.
class _PingChip extends ConsumerStatefulWidget {
  const _PingChip();

  @override
  ConsumerState<_PingChip> createState() => _PingChipState();
}

class _PingChipState extends ConsumerState<_PingChip> {
  /// WebRTC refreshes the figure about once a second; every two is plenty
  /// for a number people glance at.
  static const _every = Duration(seconds: 2);

  Timer? _timer;
  int? _ms;

  @override
  void initState() {
    super.initState();
    unawaited(_sample());
    _timer = Timer.periodic(_every, (_) => unawaited(_sample()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _sample() async {
    final ms = await ref.read(callControllerProvider).roundTripMs();
    if (mounted && ms != _ms) setState(() => _ms = ms);
  }

  @override
  Widget build(BuildContext context) {
    final ms = _ms;
    if (ms == null) return const SizedBox.shrink();
    final colors = context.colors;
    final color = pingColor(ms, colors.success, colors.warning, colors.danger);
    return AppTooltip(
      message: l10n.pingTooltip(ms),
      child: Container(
        key: const Key('call_top_ping'),
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: ShapeDecoration(
          color: color.withValues(alpha: 0.12),
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.signal_cellular_alt_rounded, size: 13, color: color),
            const SizedBox(width: 6),
            Text(
              l10n.pingMs(ms),
              style: context.text.timestamp.copyWith(
                fontSize: context.text.sized(12),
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

/// Green up to 150 ms, where people stop noticing a delay; amber up to
/// 300 ms, where they start talking over each other; red beyond.
Color pingColor(int ms, Color good, Color fair, Color poor) => ms <= 150
    ? good
    : ms <= 300
    ? fair
    : poor;

/// A plain icon button in the top bar, like the chat header's.
class _BarIcon extends StatelessWidget {
  const _BarIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTooltip(
      message: tooltip,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => Container(
          width: 34,
          height: 34,
          decoration: ShapeDecoration(
            color: selected || hovered ? colors.cardSelected : null,
            shape: context.shapes.rounded(10),
          ),
          child: Icon(
            icon,
            size: 18,
            color: selected || hovered ? colors.textHeader : colors.textMuted,
          ),
        ),
      ),
    );
  }
}

/// "4:05", "1:02:09".
String formatCallDuration(Duration elapsed) {
  final total = elapsed.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = (total % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

class _ControlBar extends ConsumerWidget {
  const _ControlBar({
    required this.controller,
    required this.layout,
    required this.pinned,
    required this.showPin,
    required this.onPin,
  });

  final LiveKitCallController controller;
  final CallLayout layout;
  final bool? pinned;
  final bool showPin;
  final VoidCallback onPin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final micLive = !controller.micMuted && !controller.deafened;
    final pip = ref.watch(pipShownProvider);
    final focus = layout == CallLayout.focus;

    Widget gap() => const SizedBox(width: 6);
    Widget divider() => Container(
      width: 1,
      height: 24,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: colors.cardBorder,
    );

    return FloatingCard(
      key: const Key('call_control_bar'),
      inCall: true,
      radius: 31,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RoundButton(
            key: const Key('call_mic'),
            icon: micLive && !controller.micBlocked ? Icons.mic : Icons.mic_off,
            tooltip: controller.micBlocked
                ? l10n.micBlocked
                : micLive
                ? l10n.mute
                : l10n.unmute,
            active: !micLive || controller.micBlocked,
            onTap: controller.micBlocked
                ? controller.showMicBlockedCard
                : () => controller.setMicMuted(!controller.micMuted),
          ),
          gap(),
          _RoundButton(
            key: const Key('call_deafen'),
            icon: controller.deafened ? Icons.headset_off : Icons.headset,
            tooltip: controller.deafened ? l10n.undeafen : l10n.deafen,
            active: controller.deafened,
            onTap: () => controller.setDeafened(!controller.deafened),
          ),
          gap(),
          _RoundButton(
            key: const Key('call_camera'),
            icon: controller.cameraOn ? Icons.videocam : Icons.videocam_off,
            tooltip: controller.cameraOn
                ? l10n.turnOffCamera
                : l10n.turnCamera2,
            onTap: () => controller.setCameraEnabled(!controller.cameraOn),
          ),
          if (browserCanShareScreen()) ...[
            gap(),
            _RoundButton(
              key: const Key('call_share'),
              icon: controller.screenSharing
                  ? Icons.stop_screen_share
                  : Icons.screen_share,
              tooltip: controller.screenSharing
                  ? l10n.sharing
                  : l10n.shareScreen,
              onTap: () => shareScreenButton(context, ref),
            ),
          ],
          divider(),
          _RoundButton(
            key: const Key('call_layout'),
            icon: focus ? Icons.grid_view : Icons.view_quilt_outlined,
            tooltip: focus ? l10n.grid : l10n.focus,
            onTap: () {
              ref.read(focusedTileProvider.notifier).set(null);
              ref
                  .read(callViewPrefsProvider.notifier)
                  .update(
                    (p) => p.copyWith(
                      layout: focus ? CallLayout.grid : CallLayout.focus,
                    ),
                  );
            },
          ),
          gap(),
          _RoundButton(
            key: const Key('call_pip'),
            icon: Icons.picture_in_picture_alt,
            tooltip: pip ? l10n.hideFloatingVideo : l10n.showFloatingVideo,
            active: pip,
            onTap: ref.read(pipShownProvider.notifier).toggle,
          ),
          gap(),
          if (!ChatWindowScope.of(context)) ...[
            _RoundButton(
              key: const Key('call_to_side'),
              icon: Icons.view_sidebar_outlined,
              tooltip: l10n.moveCallSideCard,
              onTap: ref.read(callInSideCardProvider.notifier).move,
            ),
            gap(),
          ],
          _RoundButton(
            key: const Key('call_show_chat'),
            icon: Icons.chat_bubble_outline,
            tooltip: l10n.showChat,
            onTap: ref.read(timelinePreferredProvider.notifier).showTimeline,
          ),
          if (showPin && pinned != null) ...[
            gap(),
            _RoundButton(
              key: const Key('call_controls_pin'),
              icon: pinned! ? Icons.push_pin : Icons.push_pin_outlined,
              tooltip: pinned! ? l10n.unpinBar : l10n.pinBar,
              onTap: onPin,
            ),
          ],
          divider(),
          _RoundButton(
            key: const Key('call_leave'),
            width: 60,
            icon: Icons.call_end,
            tooltip: l10n.disconnect,
            danger: true,
            onTap: controller.leave,
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatefulWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.width,
    this.active = false,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  static const double size = 44;

  /// Wider than high: a pill, for the mic and Disconnect.
  final double? width;
  final bool active;
  final bool danger;

  @override
  State<_RoundButton> createState() => _RoundButtonState();
}

class _RoundButtonState extends State<_RoundButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fill = widget.danger
        ? colors.danger
        : widget.active
        ? colors.voiceMutedIcon.withValues(alpha: 0.25)
        : _hover
        ? colors.cardSelected
        : colors.listItemHover;
    final iconColor = widget.danger
        ? colors.textOnAccent
        : widget.active
        ? colors.voiceMutedIcon
        : colors.textPrimary;
    return AppTooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _hover ? 1.06 : 1,
            duration: const Duration(milliseconds: 140),
            child: Container(
              width: widget.width ?? _RoundButton.size,
              height: _RoundButton.size,
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(_RoundButton.size / 2),
              ),
              child: Icon(
                widget.icon,
                size: _RoundButton.size * 0.46,
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
