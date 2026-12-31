// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rooms/room_list_provider.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../common/app_error_view.dart';
import '../../common/app_splash.dart';
import '../../home/for_you.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/chat_windows.dart';
import '../chat_prefs.dart';
import '../../common/hoverable.dart';
import '../../shell/split_view.dart';
import '../composer_target.dart';
import '../highlight_provider.dart';
import '../jump_answer.dart';
import '../pinned_messages.dart';
import '../message_item.dart';
import '../read_receipt_sender.dart';
import '../threads/open_thread.dart';
import '../threads/thread_summary.dart';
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
/// Most jumps go somewhere near, and paging keeps one unbroken list. Anything
/// further back is opened on its own, with the history around it.
const _maxRevealPages = 4;

/// How many pages a jump looks through for a row next to an event that has
/// none of its own.
const _maxBesidePages = 10;

/// The same when the history around the message cannot be fetched (offline):
/// 2,000 events, most of them likely in the store.
const _maxOfflineRevealPages = 40;

/// How many screens to look through for the target row once it is loaded.
const _maxRevealSteps = 60;

class MessageList extends ConsumerStatefulWidget {
  const MessageList({
    super.key,
    required this.roomId,
    required this.roomName,
    this.padding = const EdgeInsets.only(bottom: 16),
    this.jumpAnswers,
  });

  /// Leads to the composer below, for jumps that end in an answer.
  final JumpAnswerLink? jumpAnswers;

  final String roomId;
  final String roomName;

  /// Room left around the messages. The floating layouts scroll the list
  /// under the header and composer cards, so they leave room for both.
  final EdgeInsets padding;

  @override
  ConsumerState<MessageList> createState() => _MessageListOpenState();
}

class _MessageListOpenState extends ConsumerState<MessageList> {
  final _place = _ReadingPlace();

  @override
  Widget build(BuildContext context) => _MessageList(
    // Another one opens once the rooms were loaded anew.
    key: ObjectKey(ref.watch(timelineControllerProvider(widget.roomId))),
    roomId: widget.roomId,
    roomName: widget.roomName,
    padding: widget.padding,
    jumpAnswers: widget.jumpAnswers,
    place: _place,
  );
}

/// Where in history a list was read when another one took its place.
class _ReadingPlace {
  String? eventId;

  /// Whether that list had lost its place as well.
  bool lost = false;
}

class _MessageList extends ConsumerStatefulWidget {
  const _MessageList({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.padding,
    required this.jumpAnswers,
    required this.place,
  });

  final _ReadingPlace place;

  final JumpAnswerLink? jumpAnswers;
  final String roomId;
  final String roomName;
  final EdgeInsets padding;

  @override
  ConsumerState<_MessageList> createState() => _MessageListState();
}

class _MessageListState extends ConsumerState<_MessageList> {
  /// Replaced when the list starts over: see [_followWindow].
  var _scroll = ScrollController();

  /// [TimelineController.window] as [_scroll] belongs to.
  Object? _window;

  /// Which part of the list in [TimelineController.window] keeps its place.
  final _windowCenter = GlobalKey();

  /// Counts the jumps, so that a newer one ends the one under way.
  int _reveals = 0;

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
    _window = _controller.window;
    _awayFromNewest.value = _window != null;
    _newestShown = _controller.reachesNewest;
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
      unawaited(_reveal(pending));
    } else if (widget.place.eventId case final eventId?) {
      unawaited(
        _reveal(
          HighlightRequest(roomId: widget.roomId, eventId: eventId, seq: 0),
          goingOn: true,
        ),
      );
    }
    _lost = widget.place.lost;
    widget.place.lost = false;
    // Not before a jump has begun: the timeline can be there already.
    _markReadIfLooking();
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _lifecycle?.dispose();
    _inView.set(widget.roomId, this, looking: false);
    _controller
      ..setReading(this, reading: false)
      ..removeListener(_onTimelineChanged);
    _receipts.dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _awayFromNewest.dispose();
    super.dispose();
  }

  /// Whether the list is far enough from the newest message to offer the way
  /// back: more than a screen and a half up.
  final _awayFromNewest = ValueNotifier(false);

  /// Tells the list that takes this one's place where to go on.
  void _keepPlace() {
    // Not there yet itself.
    if (_revealing && widget.place.eventId != null) return;
    widget.place
      ..eventId = _placeRead()
      ..lost = _lost;
  }

  /// The message in the middle of the list, or null at the newest end.
  String? _placeRead() {
    if (!_scroll.hasClients ||
        (_newestShown && isAtNewestEnd(_scroll.position))) {
      return null;
    }
    final list = context.findRenderObject();
    if (list is! RenderBox || !list.hasSize) return null;
    // The server does not give those out any more.
    final ignored = ref.read(clientProvider).ignoredUsers.toSet();
    final events = {
      for (final item in _controller.items)
        item.key: switch (item) {
          MessageItem() => item.original,
          SystemItem() => item.event,
          _ => null,
        },
    };
    final middle = list.size.height / 2;
    String? nearest;
    var distance = double.infinity;
    var gone = true;
    void visit(Element element) {
      final key = element.widget.key;
      final event = key is ValueKey<String> ? events[key.value] : null;
      if (event == null) return element.visitChildren(visit);
      final row = element.renderObject;
      if (row is! RenderBox || !row.hasSize) return;
      final top = row.localToGlobal(Offset.zero, ancestor: list).dy;
      final away = math.max(top - middle, middle - top - row.size.height);
      final isGone = ignored.contains(event.senderId);
      if (isGone == gone ? away < distance : gone) {
        (nearest, distance, gone) = (event.eventId, away, isGone);
      }
    }

    context.visitChildElements(visit);
    return nearest;
  }

  void _toNewest() {
    // A jump still loading must not take the list away again later.
    _reveals++;
    _revealing = false;
    widget.place.eventId = null;
    _lost = false;
    _fadeHighlight();
    if (ref.read(highlightedEventProvider)?.roomId == widget.roomId) {
      ref.read(highlightedEventProvider.notifier).clear();
    }
    final inHistory = _controller.window != null;
    _controller.returnToNewest();
    if (inHistory) return;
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
    _lost = false;
    if (_scroll.hasClients) {
      final position = _scroll.position;
      _awayFromNewest.value =
          _controller.window != null ||
          position.pixels > position.viewportDimension * 1.5;
      _controller.setReading(this, reading: !isAtNewestEnd(position));
    }
    if (_backAtNewest()) return;
    _maybePaginate();
    // Scrolling back down to the newest end is the other way somebody reads
    // what arrived while they were up in history.
    _markReadIfLooking();
  }

  /// [TimelineController.reachesNewest] at the last change. The controller is
  /// closed, and its window with it, by the time [_keepPlace] asks.
  bool _newestShown = true;

  void _onTimelineChanged() {
    if (!mounted) return;
    _newestShown = _controller.reachesNewest;
    _followWindow();
    _followNewest();
    // What comes in is seen to come.
    _newestWhenLost ??= _controller.newestSyncedEventId;
    if (_controller.newestSyncedEventId != _newestWhenLost) _lost = false;
    _markReadIfLooking();
    _scheduleFill();
  }

  /// Whether the history shown reached the newest message at the last change.
  bool _reachedNewest = false;

  bool _followScheduled = false;

  /// Lets new messages push the list up in history too, where they are added
  /// below what is in view. That stays open at its newest end while another
  /// list reads in it; see [_backAtNewest].
  void _followNewest() {
    final reached = _controller.window != null && _controller.reachesNewest;
    // A page that has just joined the newest messages is still to be read.
    final followed = reached && _reachedNewest;
    _reachedNewest = reached;
    if (!followed ||
        _followScheduled ||
        _revealing ||
        !_scroll.hasClients ||
        !isAtNewestEnd(_scroll.position)) {
      return;
    }
    final scroll = _scroll;
    final before = scroll.position.minScrollExtent;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      if (!mounted ||
          _revealing ||
          !identical(scroll, _scroll) ||
          !scroll.hasClients) {
        return;
      }
      final position = scroll.position;
      final added = before - position.minScrollExtent;
      // Moving the list would cut off a drag or a fling.
      if (added <= 0 || position.isScrollingNotifier.value) return;
      position.jumpTo(position.pixels - added);
    });
  }

  /// Starts over at the newest end when the timeline shows another stretch of
  /// history. A new scroll controller, since the old position means nothing
  /// there; the old one is still attached until the list has been rebuilt.
  void _followWindow() {
    final window = _controller.window;
    if (identical(window, _window)) return;
    _window = window;
    _reachedNewest = false;
    final old = _scroll..removeListener(_onScroll);
    _awaitingRest = false;
    _scroll = ScrollController(
      keepScrollOffset: false,
      initialScrollOffset: _fromNewest,
    )..addListener(_onScroll);
    _fromNewest = 0;
    _awayFromNewest.value = window != null;
    _controller.setReading(this, reading: false);
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  /// Leaves history that was jumped to once it has been read down to the
  /// newest message, so that new ones push the list up again. Looks the same:
  /// both end with the same messages. Only ask when the list is laid out.
  bool _backAtNewest() {
    if (_controller.window == null ||
        !_controller.reachesNewest ||
        _revealing ||
        _controller.othersReading(this) ||
        !_scroll.hasClients ||
        !isAtNewestEnd(_scroll.position)) {
      return false;
    }
    // A new list would cut off the drag or the fling.
    final scrolling = _scroll.position.isScrollingNotifier;
    if (scrolling.value) {
      if (_awaitingRest) return false;
      _awaitingRest = true;
      void atRest() {
        if (scrolling.value) return;
        scrolling.removeListener(atRest);
        _awaitingRest = false;
        if (mounted) _backAtNewest();
      }

      scrolling.addListener(atRest);
      return false;
    }
    final window = _controller.window;
    // Not from here: this can be the middle of a layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Another jump may have begun since, or a sync have left a gap.
      if (mounted &&
          !_revealing &&
          identical(window, _controller.window) &&
          _controller.reachesNewest &&
          !_controller.othersReading(this) &&
          _scroll.hasClients &&
          isAtNewestEnd(_scroll.position)) {
        final position = _scroll.position;
        _fromNewest = math.max(0, position.pixels - position.minScrollExtent);
        _controller.showNewest();
        _fromNewest = 0;
      }
    });
    WidgetsBinding.instance.scheduleFrame();
    return true;
  }

  /// How far from the newest end the next list starts, so that what is read
  /// stays where it is.
  double _fromNewest = 0;

  /// Whether [_backAtNewest] waits for the list to stop moving.
  bool _awaitingRest = false;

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
      if (controller.status != TimelineStatus.ready) return;
      // Rows added below take the list away from the end without a scroll.
      if (_scroll.hasClients) {
        controller.setReading(this, reading: !isAtNewestEnd(_scroll.position));
      }
      if (_backAtNewest()) return;
      final older =
          !controller.isLoadingMore &&
          controller.canLoadMore &&
          !controller.historyStalled;
      final newer =
          !controller.reachesNewest &&
          !controller.isLoadingNewer &&
          !controller.newerStalled;
      if (older || newer) _maybePaginate();
    });
    // Nothing else may be drawing, and a post-frame callback waits for a frame.
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Tells the receipt sender what is newest, and whether it is being looked at.
  void _markReadIfLooking() {
    if (_controller.status != TimelineStatus.ready) return;
    // Before the first layout there is no scroll position, and the list
    // starts pinned to the newest end — so "no clients yet" is at the bottom.
    // History that was jumped to is not the newest end, wherever it is
    // scrolled, until it has been read down to there.
    // Nor is where a jump passes through.
    final atBottom =
        _controller.reachesNewest &&
        !_revealing &&
        !_lost &&
        (!_scroll.hasClients || isAtNewestEnd(_scroll.position));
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
    final position = _scroll.position;
    if (position.maxScrollExtent - position.pixels <= _paginationThreshold) {
      unawaited(_controller.loadMore());
    }
    if (!_controller.reachesNewest &&
        position.pixels - position.minScrollExtent <= _paginationThreshold) {
      unawaited(_controller.loadNewer());
    }
  }

  /// Scrolls to the message asked for and marks it. Not when [goingOn], which
  /// is where the list before this one was read.
  Future<void> _reveal(HighlightRequest request, {bool goingOn = false}) async {
    final eventId = request.eventId;
    final reveal = ++_reveals;
    final returns = _controller.returns;
    _revealing = true;
    _goingOn = goingOn;
    _controller.cancelOpening(except: eventId);
    try {
      await _revealAs(reveal, returns, request);
    } finally {
      if (mounted && reveal == _reveals) {
        _revealing = false;
        widget.place.eventId = null;
        _fadeHighlight();
        // Ended by going back: it must not start over later.
        if (returns != _controller.returns &&
            ref.read(highlightedEventProvider)?.eventId == eventId) {
          ref.read(highlightedEventProvider.notifier).clear();
        }
        _markReadIfLooking();
        // Nothing else asks whether the jump ended at the newest message.
        _scheduleFill();
      }
    }
  }

  /// Whether a jump is under way, whose scrolling is not the user's.
  bool _revealing = false;

  /// Whether the place to go on at was not found. The newest messages are only
  /// shown for want of it, and not read.
  bool _lost = false;
  String? _newestWhenLost;

  /// Whether the newest jump only goes on where the last list was read.
  bool _goingOn = false;

  Future<void> _revealAs(
    int reveal,
    int returns,
    HighlightRequest request,
  ) async {
    final eventId = request.eventId;
    final goingOn = _goingOn;
    final controller = _controller;
    bool gone() =>
        !mounted || reveal != _reveals || returns != controller.returns;

    // Who was typing where when the jump began. After the frame: by then the
    // search card has handed the focus back, and the composer is there.
    final live = ref.read(liveComposersProvider);
    // A room in a window of its own is answered there, not in a call's chat
    // that shows it as well.
    final window = ref
        .read(chatWindowsProvider.notifier)
        .entryFor(widget.roomId);
    // Unless that window shows the call instead of the chat.
    final elsewhere =
        window != null &&
        window.viewId != _windowViewId &&
        live.all.any(
          (c) => c.scope == widget.roomId && c.windowViewId == window.viewId,
        );
    final plain = !request.answer || request.stale;
    final wanted = !plain && !elsewhere;
    // In any case not within the build that mounts this list.
    await (wanted ? WidgetsBinding.instance.endOfFrame : Future<void>.value());
    if (gone()) return;
    // Whether this one is answered or not, the message jumped to before no
    // longer is, even if this jump is broken off.
    if (!goingOn && (plain || !elsewhere)) endSuggestions(ref, widget.roomId);
    final composer = widget.jumpAnswers;
    final typing = TypingSnapshot.now();
    final touches = live.touches;
    final targets = ref.read(composerTargetsProvider);
    final active = ref.read(activeRoomIdProvider);
    final inFront = _windowInFront;
    // Whoever has gone on to something else by the time the message is there
    // is left alone. A click into the composer below is no such thing.
    bool answers(String scope) =>
        wanted &&
        ref.read(composerTargetsProvider)[scope] == targets[scope] &&
        touches == live.touches &&
        (!inFront || _windowInFront) &&
        {active, widget.roomId}.contains(ref.read(activeRoomIdProvider)) &&
        (!typing.movedOn || (composer?.focused ?? false)) &&
        (ModalRoute.isCurrentOf(context) ?? true);

    // Jumping from another room mounts this list and the timeline at the same
    // moment, so on arrival there is usually nothing loaded yet. Hunting now
    // would find no event, see `canLoadMore` false because there is no timeline
    // to page, and give up before the room had opened.
    await _awaitTimeline(controller);
    // The store has much to do right after the rooms were loaded anew.
    for (var more = 0; goingOn && more < 7; more++) {
      if (gone() || controller.status != TimelineStatus.loading) break;
      await _awaitTimeline(controller);
    }
    if (gone()) return;
    if (controller.status != TimelineStatus.ready) {
      _lost = goingOn;
      return;
    }

    // A message in a thread has no row here: it is shown in its thread.
    Future<bool> openedThread(String? rootId) async {
      if (rootId == null || goingOn || request.target != JumpTarget.message) {
        return false;
      }
      ref.read(highlightedEventProvider.notifier).clear();
      // The jump ends here: what follows can be a dialog, and lasts until
      // that is closed.
      _revealing = false;
      _fadeHighlight();
      _markReadIfLooking();
      final event = controller.knownOriginal(eventId);
      final scope = composerScopeKey(widget.roomId, threadRootId: rootId);
      final answer = answers(scope);
      // The side card shows the threads of the chat that has the focus.
      if (answer) _focusPane();
      // The window it is answered in opens the thread itself.
      if (!plain && elsewhere) return true;
      await openThread(
        context,
        ref,
        roomId: widget.roomId,
        rootId: rootId,
        focusComposer: answer,
        answer: answer ? event : null,
      );
      return true;
    }

    if (await openedThread(controller.threadRootOfLoaded(eventId))) return;

    // Somewhere else in history: the newest messages may have it.
    if (controller.window != null && controller.indexNearEvent(eventId) < 0) {
      if (controller.liveTimeline!.events.any((e) => e.eventId == eventId)) {
        controller.showNewest();
      }
    }

    // The message may be older than the first page. Pull history until it turns
    // up, or until there is no more to pull.
    Future<void> hunt(int pages) async {
      for (var page = 0; page < pages; page++) {
        if (controller.indexNearEvent(eventId) >= 0 ||
            !controller.canLoadMore ||
            controller.historyStalled) {
          return;
        }
        if (controller.isLoadingMore) {
          await _awaitPage(controller);
        } else {
          await controller.loadMore();
        }
        if (gone()) return;
      }
    }

    if (controller.window == null) await hunt(_maxRevealPages);
    if (gone()) return;

    // Too far back to page to: open the history around it instead.
    if (controller.indexNearEvent(eventId) < 0) {
      // A message in a thread opens the thread, and leaves the room where it
      // is.
      if (request.target == JumpTarget.message) {
        await controller.fetchEvent(eventId);
        if (gone()) return;
        final found = controller.knownOriginal(eventId);
        if (found != null && await openedThread(threadRootIdOf(found))) return;
      }
      final result = await controller.openAround(eventId);
      if (gone()) return;
      // What is open stays open unless the message can be paged to.
      final pageable =
          result == AroundResult.unreachable &&
          (controller.window == null || await controller.isStored(eventId));
      if (gone()) return;
      if (pageable) {
        controller.showNewest();
        await hunt(_maxOfflineRevealPages);
        if (gone()) return;
      }
    }
    if (await openedThread(controller.threadRootOfLoaded(eventId))) return;

    // Nothing drawn on the side that was asked for, such as the start of a
    // day full of call events: look a little further.
    final newer = request.target == JumpTarget.dayStart;
    for (var page = 0; page < _maxBesidePages; page++) {
      if (!controller.lacksRowBeside(eventId, newer: newer)) break;
      if (newer) {
        if (controller.reachesNewest || controller.newerStalled) break;
        if (controller.isLoadingNewer) {
          await _awaitUntil(controller, () => !controller.isLoadingNewer);
        } else {
          await controller.loadNewer();
        }
      } else {
        if (!controller.canLoadMore || controller.historyStalled) break;
        if (controller.isLoadingMore) {
          await _awaitPage(controller);
        } else {
          await controller.loadMore();
        }
      }
      if (gone()) return;
    }

    // Mark it even when it could not be found: the wash is what identifies the
    // message once the user scrolls to it themselves, and marking nothing would
    // make a failed jump indistinguishable from a jump to the wrong place.
    final index = controller.indexNearEvent(eventId, newerFirst: newer);
    _setHighlight(index < 0 ? eventId : controller.items[index].key);
    if (!goingOn) ref.read(highlightedEventProvider.notifier).clear();
    _lost = goingOn && index < 0;
    _newestWhenLost = controller.newestSyncedEventId;
    if (index >= 0) await _scrollToHighlight(index, gone);
    if (gone()) return;
    if (widget.jumpAnswers == null || !answers(widget.roomId)) {
      return;
    }
    _focusPane();
    widget.jumpAnswers?.answer(controller.knownOriginal(eventId));
  }

  /// Gives this chat the focus of a split view, as a click in it would.
  void _focusPane() {
    if (_windowViewId != null) return;
    final split = ref.read(splitViewProvider);
    if (!ref.read(visibleRoomIdsProvider).contains(widget.roomId)) return;
    ref
        .read(splitViewProvider.notifier)
        .focus(second: split.roomId == widget.roomId);
  }

  /// Brings the highlighted row, at [index], to the middle.
  ///
  /// The list builds its rows lazily and they have no fixed height, so there
  /// is no offset to scroll to directly. This is what avoids pulling in a
  /// positioned-list package for one screen: aim with the list's own estimate
  /// of its length, look around there if the row is not among those built,
  /// then let `ensureVisible` correct it.
  Future<void> _scrollToHighlight(int index, bool Function() gone) async {
    Future<bool> built() async {
      await WidgetsBinding.instance.endOfFrame;
      return !gone() && (_highlightKey.currentContext?.mounted ?? false);
    }

    // A list that has just been replaced has no position before this.
    if (!await built()) {
      if (gone() || !_scroll.hasClients) return;
      final position = _scroll.position;
      final count = _controller.items.length;
      final anchor = _controller.window == null
          ? 0
          : _controller.windowAnchorIndex;
      // Rows before the anchor lie at negative offsets.
      final aim = index >= anchor
          ? position.maxScrollExtent * (index - anchor) / (count - anchor)
          : position.minScrollExtent * (anchor - index) / anchor;
      _scroll.jumpTo(
        aim.clamp(position.minScrollExtent, position.maxScrollExtent),
      );

      // Further and further away from there, in both directions.
      var found = await built();
      for (var step = 1; !found && step <= _maxRevealSteps; step++) {
        if (gone() || !_scroll.hasClients) return;
        final position = _scroll.position;
        final away = position.viewportDimension * ((step + 1) ~/ 2);
        final target = aim + (step.isOdd ? away : -away);
        if (target > position.maxScrollExtent + position.viewportDimension ||
            target < position.minScrollExtent - position.viewportDimension) {
          continue;
        }
        _scroll.jumpTo(
          target.clamp(position.minScrollExtent, position.maxScrollExtent),
        );
        found = await built();
      }
      if (!found) {
        // Better near it than wherever the search ended.
        if (!gone() && _scroll.hasClients) {
          final position = _scroll.position;
          _scroll.jumpTo(
            aim.clamp(position.minScrollExtent, position.maxScrollExtent),
          );
        }
        return;
      }
    }
    if (gone()) return;
    await Scrollable.ensureVisible(
      _highlightKey.currentContext!,
      alignment: 0.5,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  /// Waits for the page of history that is already on its way.
  Future<void> _awaitPage(TimelineController controller) =>
      _awaitUntil(controller, () => !controller.isLoadingMore);

  /// Waits for the timeline's first page, or gives up.
  ///
  /// Listener-driven rather than frame-polled: opening a cold room can take a
  /// second or more, and spinning frames to find out would burn a whole core to
  /// learn nothing. The timeout is the escape hatch for a room that never
  /// resolves, where a jump that quietly does nothing beats one that hangs.
  Future<void> _awaitTimeline(TimelineController controller) => _awaitUntil(
    controller,
    () => controller.status != TimelineStatus.loading,
  );

  Future<void> _awaitUntil(
    TimelineController controller,
    bool Function() reached,
  ) async {
    if (reached()) return;

    final ready = Completer<void>();
    void check() {
      if (reached() && !ready.isCompleted) ready.complete();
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
  }

  /// Takes the mark away again after a while. Not from when it was set: the
  /// row can take a while to be found, and is found by its mark.
  void _fadeHighlight() {
    if (_highlightedEventId == null || (_highlightTimer?.isActive ?? false)) {
      return;
    }
    _highlightTimer = Timer(_highlightDuration, () {
      if (mounted) setState(() => _highlightedEventId = null);
    });
  }

  /// The list while it shows history far back, which grows at both ends.
  ///
  /// Rows added at the newest end of an ordinary list push everything else
  /// up. Here they go into a list of their own on the other side of the
  /// scroll view's center, at negative offsets, and what is on screen stays.
  Widget _windowed(
    TimelineController controller,
    Widget Function(int index) row,
    Widget Function() oldest,
  ) {
    final count = controller.items.length;
    final anchor = controller.windowAnchorIndex;
    final padding = widget.padding;
    return CustomScrollView(
      controller: _scroll,
      reverse: true,
      center: _windowCenter,
      slivers: [
        SliverPadding(
          padding: padding.copyWith(top: 0),
          sliver: SliverList.builder(
            itemCount: anchor + (controller.reachesNewest ? 0 : 1),
            itemBuilder: (context, index) => index < anchor
                ? row(anchor - 1 - index)
                : controller.newerStalled && !controller.isLoadingNewer
                ? HistoryResume(
                    newer: true,
                    onPressed: () =>
                        unawaited(controller.loadNewer(resume: true)),
                  )
                : const HistoryLoader(),
          ),
        ),
        SliverPadding(
          key: _windowCenter,
          padding: padding.copyWith(bottom: 0),
          sliver: SliverList.builder(
            itemCount: count - anchor + 1,
            itemBuilder: (context, index) =>
                anchor + index == count ? oldest() : row(anchor + index),
          ),
        ),
      ],
    );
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

    ref.listen(roomsLoadedAnewProvider, (_, _) => _keepPlace());

    // Requests filed while this room is already open. The one filed before the
    // list existed is picked up in initState instead.
    ref.listen(highlightedEventProvider, (_, request) {
      if (request == null || request.roomId != widget.roomId) return;
      unawaited(_reveal(request));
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

        Widget row(int index) {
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
              highlighted: highlighted && !_goingOn,
              // The scroll target, and only on the one row that is it.
              anchorKey: highlighted ? _highlightKey : null,
              readMarks: showReadMarks ? readMarks[item.key] ?? const [] : null,
              pinned: pins.contains(item.original.eventId),
              verification: item.verification,
            ),
            SystemItem() => KeyedSubtree(
              key: ValueKey(item.key),
              child: SystemEventTile(
                key: highlighted ? _highlightKey : null,
                event: item.event,
                declinedBy: item.declinedBy,
              ),
            ),
            DateSeparatorItem() => DateSeparator(
              key: ValueKey(item.key),
              date: item.date,
            ),
          };
        }

        // The far end of the list: the loader or the start-of-history block.
        Widget oldest() {
          if (!controller.canLoadMore) {
            return ChannelWelcome(
              roomName: widget.roomName,
              group: switch (ref.watch(roomHeaderProvider(widget.roomId))) {
                final header? when header.isGroup => header,
                _ => null,
              },
            );
          }
          return controller.historyStalled && !controller.isLoadingMore
              ? HistoryResume(
                  onPressed: () => unawaited(controller.loadMore(resume: true)),
                )
              : const HistoryLoader();
        }

        final window = controller.window;
        final list = Scrollbar(
          key: ObjectKey(window),
          controller: _scroll,
          child: window != null
              ? _windowed(controller, row, oldest)
              : ListView.builder(
                  controller: _scroll,
                  reverse: true,
                  padding: widget.padding,
                  // One extra row at the end, visually the top.
                  itemCount: items.length + 1,
                  itemBuilder: (context, index) =>
                      index == items.length ? oldest() : row(index),
                ),
        );
        return Stack(
          children: [
            Listener(
              onPointerDown: (_) {
                if (!_lost) return;
                _lost = false;
                _markReadIfLooking();
              },
              child: list,
            ),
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
