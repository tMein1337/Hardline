// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../common/app_error_view.dart';
import '../../common/app_splash.dart';
import '../../home/for_you.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/chat_windows.dart';
import '../chat_prefs.dart';
import '../../common/hoverable.dart';
import '../highlight_provider.dart';
import '../pinned_messages.dart';
import '../message_item.dart';
import '../read_receipt_sender.dart';
import '../threads/open_thread.dart';
import '../timeline_controller.dart';
import '../timeline_provider.dart';
import 'date_separator.dart';
import 'history_loader.dart';
import 'message_tile.dart';
import 'system_event_tile.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';

/// How close to the top edge triggers loading the next page.
const _paginationThreshold = 400.0;

/// How long a jumped-to message stays washed before fading back.
const _highlightDuration = Duration(milliseconds: 2500);

/// Pages pulled while hunting for a message that is not loaded yet.
///
/// The activity summary only ever points at something inside its "recent"
/// window, so the target is almost always on the first page already. This is
/// the ceiling for the case where it is not, so a jump to something the room
/// has long since scrolled past stops rather than paginating to the start of
/// history.
const _maxRevealPages = 4;

/// The same for a jump to a date or to the first unread message: 2,000
/// events, a few seconds on a busy room, where giving up early would leave
/// the jump doing nothing at all.
const _maxDeepRevealPages = 40;

/// Frames to wait for the target row to be laid out before giving up.
const _maxRevealFrames = 3;

class MessageList extends ConsumerStatefulWidget {
  const MessageList({
    super.key,
    required this.roomId,
    required this.roomName,
    this.padding = const EdgeInsets.only(bottom: 16),
  });

  final String roomId;
  final String roomName;

  /// Room left around the messages. The floating layouts scroll the list
  /// under the header and composer cards, so they leave room for both.
  final EdgeInsets padding;

  @override
  ConsumerState<MessageList> createState() => _MessageListState();
}

class _MessageListState extends ConsumerState<MessageList> {
  final _scroll = ScrollController();

  /// Attached to the highlighted row only, so `ensureVisible` has something to
  /// aim at. One key rather than one per row: only one message is ever the
  /// target, and a map of keys would have to be rebuilt with the list.
  final _highlightKey = GlobalKey();

  String? _highlightedEventId;
  Timer? _highlightTimer;

  late final TimelineController _controller;
  late final ReadReceiptSender _receipts;

  /// Re-marks the room read when the window comes back.
  ///
  /// The three existing triggers are room open, a new event, and scrolling.
  /// None of them fires for the commonest case there is: the app was behind
  /// something else while messages arrived, and is now in front with the
  /// newest one already on screen. `ReadReceiptSender` refuses to send while
  /// the window is hidden — correctly — so those events stayed unread until
  /// something else happened to move.
  AppLifecycleListener? _lifecycle;

  /// Kept from [initState]: [dispose] must sign this list out of it, and
  /// may not use `ref` any more by then.
  late final RoomsInView _inView;

  /// The chat window this list is in, or null in the main window.
  int? _windowViewId;

  /// Whether this list's window is the app's window in front: the chat
  /// window that is, or the main window while no chat window is. Each of
  /// them counts as "resumed" while any has the focus.
  bool get _windowInFront {
    final entries = ref.read(chatWindowsProvider);
    final viewId = _windowViewId;
    if (viewId == null) {
      return entries.isEmpty || ref.read(mainWindowStateProvider).active;
    }
    return entries.any((entry) => entry.viewId == viewId && entry.active);
  }

  /// Whether the window this list is in is on screen (not minimised).
  bool _windowShown() {
    final viewId = _windowViewId;
    if (viewId == null) {
      return ref.read(chatWindowsProvider).isEmpty ||
          ref.read(mainWindowStateProvider).visible;
    }
    return ref
        .read(chatWindowsProvider)
        .any((entry) => entry.viewId == viewId && entry.visible);
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);

    // Stable for the life of this widget: both are keyed by room id, so a room
    // switch replaces the whole state object rather than repointing it.
    _controller = ref.read(timelineControllerProvider(widget.roomId));
    _inView = ref.read(roomsInViewProvider);
    _windowViewId = ChatWindowScope.viewIdOf(context);
    _receipts = ReadReceiptSender(
      client: ref.read(clientProvider),
      roomId: widget.roomId,
      shown: _windowShown,
    );
    // The controller notifies on every timeline change, which is exactly when
    // "the newest event" can have moved.
    _controller.addListener(_onTimelineChanged);
    _markReadIfLooking();
    _scheduleFill();
    // Every change counts, not only coming back: losing focus or hiding
    // means this room is no longer being looked at.
    _lifecycle = AppLifecycleListener(
      onStateChange: (_) => _markReadIfLooking(),
    );

    // A request filed *before* this list existed — which is what clicking an
    // activity row in another room does, since selecting the room rebuilds the
    // chat panel — is already sitting in the provider when we mount.
    final pending = ref.read(highlightedEventProvider);
    if (pending != null && pending.roomId == widget.roomId) {
      unawaited(_reveal(pending.eventId, deep: pending.deep));
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _lifecycle?.dispose();
    _inView.set(widget.roomId, this, looking: false);
    _controller.removeListener(_onTimelineChanged);
    _receipts.dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _awayFromNewest.dispose();
    super.dispose();
  }

  /// Whether the list is far enough from the newest message to offer the way
  /// back: more than a screen and a half up.
  final _awayFromNewest = ValueNotifier(false);

  void _toNewest() {
    if (!_scroll.hasClients) return;
    unawaited(
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      ),
    );
  }

  void _onScroll() {
    if (_scroll.hasClients) {
      final position = _scroll.position;
      _awayFromNewest.value =
          position.pixels > position.viewportDimension * 1.5;
    }
    _maybePaginate();
    // Scrolling back down to the newest end is the other way somebody reads
    // what arrived while they were up in history.
    _markReadIfLooking();
  }

  void _onTimelineChanged() {
    if (!mounted) return;
    _markReadIfLooking();
    _scheduleFill();
  }

  bool _fillScheduled = false;

  /// Pulls older messages while the rows do not reach the top of the list.
  ///
  /// Pagination otherwise only follows scrolling. A page that draws few or no
  /// rows — call signalling, reactions, messages that cannot be decrypted —
  /// leaves nothing to scroll, and the list would sit under a spinner that
  /// nothing ever ends. Checked after layout, when the extent is known; each
  /// page that lands notifies, which checks again.
  void _scheduleFill() {
    if (_fillScheduled) return;
    _fillScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fillScheduled = false;
      if (!mounted) return;
      final controller = _controller;
      if (controller.status != TimelineStatus.ready ||
          controller.isLoadingMore ||
          !controller.canLoadMore ||
          controller.historyStalled) {
        return;
      }
      _maybePaginate();
    });
    // Nothing else may be drawing, and a post-frame callback waits for a frame.
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Tells the receipt sender what is newest, and whether it is being looked at.
  void _markReadIfLooking() {
    if (_controller.status != TimelineStatus.ready) return;
    // Before the first layout there is no scroll position, and the list
    // starts pinned to the newest end — so "no clients yet" is at the bottom.
    final atBottom = !_scroll.hasClients || isAtNewestEnd(_scroll.position);
    _receipts.onNewest(_controller.newestSyncedEventId, atBottom: atBottom);
    // A reaction moves no read receipt, so Home's "For you" is told directly
    // that this room has been looked at, and is still being looked at.
    final looking =
        atBottom &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        _windowInFront &&
        _windowShown();
    _inView.set(widget.roomId, this, looking: looking);
    if (looking) ref.read(forYouProvider.notifier).markRoomRead(widget.roomId);
  }

  void _maybePaginate() {
    if (!_scroll.hasClients) return;
    // reverse: true means scrolling up towards older messages *increases*
    // pixels, so maxScrollExtent is the top of history.
    final distanceToTop =
        _scroll.position.maxScrollExtent - _scroll.position.pixels;
    if (distanceToTop > _paginationThreshold) return;

    unawaited(_controller.loadMore());
  }

  /// Scrolls to [eventId] and marks it.
  ///
  /// The list is a `ListView.builder` with no fixed extent, so there is no
  /// offset to scroll to directly. The two-step below is what avoids pulling in
  /// a positioned-list package for one screen: aim with the delegate's own
  /// extent estimate, then let `ensureVisible` correct it once the real row has
  /// been laid out.
  Future<void> _reveal(String eventId, {bool deep = false}) async {
    final controller = _controller;

    // Jumping from another room mounts this list and the timeline at the same
    // moment, so on arrival there is usually nothing loaded yet. Hunting now
    // would find no event, see `canLoadMore` false because there is no timeline
    // to page, and give up before the room had opened.
    await _awaitTimeline(controller);
    if (!mounted || controller.status != TimelineStatus.ready) return;

    // A message in a thread has no row here: it is shown in its thread.
    final rootId = controller.threadRootOfLoaded(eventId);
    if (rootId != null) {
      ref.read(highlightedEventProvider.notifier).clear();
      await openThread(context, ref, roomId: widget.roomId, rootId: rootId);
      return;
    }

    // The message may be older than the first page. Pull history until it turns
    // up, or until there is no more to pull.
    var index = controller.indexOfEvent(eventId);
    final pages = deep ? _maxDeepRevealPages : _maxRevealPages;
    for (var page = 0; index < 0 && page < pages; page++) {
      if (!controller.canLoadMore) break;
      await controller.loadMore();
      if (!mounted) return;
      index = controller.indexOfEvent(eventId);
    }

    // Mark it even when it could not be found: the wash is what identifies the
    // message once the user scrolls to it themselves, and marking nothing would
    // make a failed jump indistinguishable from a jump to the wrong place.
    _setHighlight(eventId);
    ref.read(highlightedEventProvider.notifier).clear();
    if (index < 0) return;

    // Aim. `maxScrollExtent` on a builder-backed list is extrapolated from the
    // children built so far, which is exactly the average-row estimate wanted
    // here — approximate, and corrected in the next step.
    if (_scroll.hasClients && controller.items.isNotEmpty) {
      final estimate =
          _scroll.position.maxScrollExtent * index / controller.items.length;
      _scroll.jumpTo(estimate.clamp(0.0, _scroll.position.maxScrollExtent));
    }

    // Correct. The row is only laid out once the aimed-at region has been
    // built, which is a frame or two away.
    for (var frame = 0; frame < _maxRevealFrames; frame++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;

      final target = _highlightKey.currentContext;
      if (target == null || !target.mounted) continue;
      await Scrollable.ensureVisible(
        target,
        alignment: 0.5,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
      return;
    }
  }

  /// Waits for the timeline's first page, or gives up.
  ///
  /// Listener-driven rather than frame-polled: opening a cold room can take a
  /// second or more, and spinning frames to find out would burn a whole core to
  /// learn nothing. The timeout is the escape hatch for a room that never
  /// resolves, where a jump that quietly does nothing beats one that hangs.
  Future<void> _awaitTimeline(TimelineController controller) async {
    if (controller.status != TimelineStatus.loading) return;

    final ready = Completer<void>();
    void check() {
      if (controller.status != TimelineStatus.loading && !ready.isCompleted) {
        ready.complete();
      }
    }

    controller.addListener(check);
    try {
      await ready.future.timeout(const Duration(seconds: 8), onTimeout: () {});
    } finally {
      // Safe even if the controller was disposed while we waited — which is
      // what a second room switch does. Only addListener asserts.
      controller.removeListener(check);
    }
  }

  void _setHighlight(String eventId) {
    _highlightTimer?.cancel();
    setState(() => _highlightedEventId = eventId);
    _highlightTimer = Timer(_highlightDuration, () {
      if (mounted) setState(() => _highlightedEventId = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(timelineControllerProvider(widget.roomId))
      ..showDeleted = ref.watch(
        chatPrefsProvider.select((prefs) => prefs.showDeleted),
      );
    final showReadMarks = ref.watch(
      chatPrefsProvider.select((prefs) => prefs.showReadReceipts),
    );
    final pins = ref.watch(pinnedMessagesProvider(widget.roomId));

    // A chat window coming to the front, or going behind, moves "looking" as
    // the app's lifecycle does for the app as a whole.
    ref.listen(chatWindowsProvider, (_, _) => _markReadIfLooking());
    ref.listen(mainWindowStateProvider, (_, _) => _markReadIfLooking());

    // Requests filed while this room is already open. The one filed before the
    // list existed is picked up in initState instead.
    ref.listen(highlightedEventProvider, (_, request) {
      if (request == null || request.roomId != widget.roomId) return;
      unawaited(_reveal(request.eventId, deep: request.deep));
    });

    // ListenableBuilder rather than provider state: the timeline changes far
    // too often to round-trip through value snapshots, and this scopes the
    // rebuild to the list alone — the header and composer are untouched.
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        switch (controller.status) {
          case TimelineStatus.loading:
            return AppSplash(transparent: true);
          case TimelineStatus.error:
            return AppErrorView(
              transparent: true,
              title: l10n.couldNotOpenRoom,
              error: controller.error ?? l10n.unknownError,
            );
          case TimelineStatus.ready:
            break;
        }

        final items = controller.items;
        final readMarks = controller.readMarks;

        final list = Scrollbar(
          controller: _scroll,
          child: ListView.builder(
            controller: _scroll,
            reverse: true,
            padding: widget.padding,
            // One extra row at the end (visually the top) for the loader or
            // the start-of-history block.
            itemCount: items.length + 1,
            itemBuilder: (context, index) {
              if (index == items.length) {
                if (!controller.canLoadMore) {
                  return ChannelWelcome(roomName: widget.roomName);
                }
                return controller.historyStalled && !controller.isLoadingMore
                    ? HistoryResume(
                        onPressed: () =>
                            unawaited(controller.loadMore(resume: true)),
                      )
                    : const HistoryLoader();
              }

              final item = items[index];
              final highlighted = item.key == _highlightedEventId;

              return switch (item) {
                MessageItem() => MessageTile(
                  key: ValueKey(item.key),
                  event: item.event,
                  original: item.original,
                  edited: item.edited,
                  reactions: item.reactions,
                  thread: item.thread,
                  showHeader: item.showHeader,
                  highlighted: highlighted,
                  // The scroll target, and only on the one row that is it.
                  anchorKey: highlighted ? _highlightKey : null,
                  readMarks: showReadMarks
                      ? readMarks[item.key] ?? const []
                      : null,
                  pinned: pins.contains(item.original.eventId),
                  verificationEnd: item.verificationEnd,
                ),
                SystemItem() => SystemEventTile(
                  key: ValueKey(item.key),
                  event: item.event,
                  declinedBy: item.declinedBy,
                ),
                DateSeparatorItem() => DateSeparator(
                  key: ValueKey(item.key),
                  date: item.date,
                ),
              };
            },
          ),
        );
        return Stack(
          children: [
            list,
            Positioned(
              left: 0,
              right: 0,
              bottom: widget.padding.bottom + 8,
              child: ValueListenableBuilder<bool>(
                valueListenable: _awayFromNewest,
                builder: (context, away, _) => away
                    ? Center(child: _JumpToLatest(onTap: _toNewest))
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The way back down after reading far up in history, or after a jump.
class _JumpToLatest extends StatelessWidget {
  const _JumpToLatest({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: colors.floatingSurface,
      elevation: 3,
      shape: StadiumBorder(side: BorderSide(color: colors.divider)),
      child: Hoverable(
        key: const Key('jump_to_latest'),
        onTap: onTap,
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: ShapeDecoration(
            color: hovered ? colors.listItemHover : null,
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.arrow_downward, size: 15, color: colors.textHeader),
              const SizedBox(width: 8),
              Text(
                l10n.jumpToLatest,
                style: context.text.timestamp.copyWith(
                  color: colors.textHeader,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
