// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:matrix/src/models/timeline_chunk.dart';

import '../../core/matrix/hardline_client.dart';
import '../../core/matrix/key_backup.dart';
import '../../core/matrix/plain_sends.dart';
import '../../core/matrix/transfers.dart';

import 'chat_prefs.dart';
import 'markdown_format.dart';
import 'mentions.dart';
import 'attachments/attachment_kind.dart';
import 'message_content.dart';
import 'message_grouping.dart';
import 'message_item.dart';
import 'reactions.dart';
import 'threads/thread_summary.dart';
import 'read_receipts.dart';
import 'voice_messages/voice_message_content.dart';
import 'voice_messages/voice_recording.dart';

enum TimelineStatus { loading, ready, error }

/// How [TimelineController.openAround] went.
enum AroundResult {
  /// The history around the message is shown.
  opened,

  /// The server answered that there is no such message for this account.
  refused,

  /// No usable answer: offline, or a server error.
  unreachable,

  /// Something else was opened, or the newest messages were asked for, while
  /// this was loading.
  superseded,
}

/// How many events to fetch per page.
const _pageSize = 50;

/// If the first page is this short it probably does not fill the viewport, so
/// another page is pulled immediately — otherwise there is nothing to scroll
/// and pagination can never trigger.
const _minEventsForViewport = 20;

/// How many pages in a row may come back without a single new row before the
/// list stops fetching on its own. A run of call signalling, reactions or
/// messages that cannot be decrypted can fill several pages with nothing to
/// draw; past this many the list asks instead of fetching forever.
const _maxPagesWithoutRows = 20;

/// Owns a room's [Timeline] and exposes it as display rows.
///
/// This is deliberately a `ChangeNotifier` rather than provider state. The
/// timeline is inherently mutable, high-frequency and imperatively paginated;
/// forcing it into value-equality snapshots would mean rebuilding a list of
/// hundreds of events on every keystroke-speed update. Riverpod still owns the
/// lifetime — see `timeline_provider.dart`.
class TimelineController extends ChangeNotifier {
  TimelineController({
    required this.client,
    required this.roomId,
    TimelineDisplay display = kDefaultTimelineDisplay,
    this.isHeldBack = _never,
    this.isOver = _never,
  }) {
    _display = display;
    assert(() {
      liveInstanceCount++;
      return true;
    }());
  }

  final Client client;
  final String roomId;

  /// Whether the room is not known to be encrypted yet, so that nothing is to
  /// be sent.
  final bool Function() isHeldBack;

  /// Whether the account is not the open one any more, and [isHeldBack] about
  /// another.
  final bool Function() isOver;

  /// Waits for as long as nobody is to write in the room, which may only turn
  /// out between two messages of one send. False if that or the account was
  /// left.
  Future<bool> untilWritable() async {
    // The room may be missing or bare until the first sync, and is to be
    // looked up again after this. One still missing then was left.
    var left = false;
    final syncs = client.onSync.stream.listen((sync) {
      if (sync.nextBatch.isEmpty) return;
      left = client.getRoomById(roomId) == null;
    });
    try {
      while (!isOver()) {
        final membership = client.getRoomById(roomId)?.membership;
        if (left || membership != null && membership != Membership.join) break;
        if (membership != null && knowsRooms(client) && !isHeldBack()) {
          return true;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    } finally {
      unawaited(syncs.cancel());
    }
    debugPrint('Did not send the rest to $roomId: it or the account was left');
    return false;
  }

  /// The room to send in. One missing for now, as after ignoring somebody, is
  /// brought back, so that the message is shown. Null for a [command]: it may go
  /// by what is known of the room, such as who may do what.
  Future<Room?> _roomToSendIn({bool command = false}) async {
    if (!knowsRooms(client) && !isOver()) {
      if (command) return null;
      if (client case final HardlineClient client) {
        try {
          await client.bringBack(roomId);
        } catch (error) {
          debugPrint('Could not bring back $roomId: $error');
        }
      }
    }
    return client.getRoomById(roomId);
  }

  static bool _never() => false;

  /// Debug-only leak counter. Switching rooms must return this to zero; a
  /// climbing value means `cancelSubscriptions` is being missed somewhere.
  @visibleForTesting
  static int liveInstanceCount = 0;

  /// The room's newest messages and what was paged in above them. Open for as
  /// long as the room is: what is new, what may be marked read and the
  /// threads always go by this one.
  Timeline? _live;

  /// A stretch of history around a message far back, fetched from the server
  /// ([openAround]). Shown instead of [_live] while it is open; it is not
  /// stored, and has a gap to [_live] until [loadNewer] closes it.
  Timeline? _window;

  /// The timeline the rows are built from.
  Timeline? get _timeline => _window ?? _live;

  /// Keep [_window] up to date; see [_watchWindow].
  final _windowSubs = <StreamSubscription<Object?>>[];

  /// Reactions on their way, so that a double click sends one.
  final _reacting = <(String, String)>{};

  /// What was deleted since the room was opened: the redaction, by the id of
  /// what it deletes. History can be on its way while a deletion arrives.
  final _deletions = <String, Event>{};
  StreamSubscription<Event>? _deletionSub;

  /// The sessions whose keys arrived since the room was opened. The same goes
  /// for them: a key can arrive while the message it is for is still loading.
  final _keysArrived = <String>{};
  StreamSubscription<String>? _keySub;

  /// Fires when this session can open the key backup, e.g. after the recovery
  /// key was entered; see [_onSecretStored].
  StreamSubscription<String>? _secretSub;

  /// Fires when a session opened without encryption has it after all.
  StreamSubscription<void>? _encryptionSub;

  /// The backup was not reached: [_onSync] tries again after [_backupRetry],
  /// which grows with every failure.
  bool _backupPending = false;
  bool _askingBackup = false;

  /// Something came up meanwhile that [_askBackup] does not cover: another
  /// key to the backup, or a page whose own request failed.
  bool _askAgain = false;
  Duration _backupWait = _firstBackupWait;
  DateTime? _backupRetry;
  static const _firstBackupWait = Duration(seconds: 5);
  static const _longestBackupWait = Duration(minutes: 5);

  /// Threads that were opened, whose roots must outlive [_window].
  final _openedThreads = <String>{};

  /// The row [_window] was laid out from; see [windowAnchorIndex].
  String? _windowAnchor;

  /// Counts what was asked to be shown, so that a slow answer cannot replace
  /// something asked for later.
  int _showRequest = 0;

  bool _disposed = false;
  bool _loadingMore = false;
  bool _lastLoadFailed = false;
  bool _loadingNewer = false;
  bool _newerFailed = false;
  int _newerPagesWithoutRows = 0;
  int _pagesWithoutRows = 0;
  Object? _error;
  TimelineStatus _status = TimelineStatus.loading;
  List<TimelineItem> _items = const [];
  late TimelineDisplay _display;

  /// Which optional rows are drawn. Setting it redraws the loaded timeline;
  /// nothing is fetched again.
  TimelineDisplay get display => _display;
  set display(TimelineDisplay next) {
    if (next == _display) return;
    _display = next;
    if (_disposed) return;
    _rebuildItems();
    notifyListeners();
  }

  Map<String, List<ReadMark>> _readMarks = const {};

  /// Receipts arrive as ephemeral sync data, which the SDK's `Timeline` does
  /// not report — it only knows about events.
  StreamSubscription<SyncUpdate>? _receiptSub;

  TimelineStatus get status => _status;
  Object? get error => _error;
  List<TimelineItem> get items => _items;

  /// Also true for a page that was asked for before [window] was opened and
  /// closed again.
  bool get isLoadingMore =>
      _loadingMore ||
      (_window == null && (_live?.isRequestingHistory ?? false));
  bool get canLoadMore {
    final window = _window;
    if (window == null) return _live?.canRequestHistory ?? false;
    // Not the SDK's own answer: it goes by how far the *store* reaches, which
    // says nothing about a stretch that came from the server.
    return window.chunk.prevBatch.isNotEmpty &&
        (window.events.isEmpty ||
            window.events.last.type != EventTypes.RoomCreate);
  }

  /// The stretch of history shown instead of the newest messages, or null.
  /// A different one is a different object, so the list can tell when to
  /// start over with its scroll position.
  Object? get window => _window;

  /// Whether the rows reach up to the newest message without a gap.
  bool get reachesNewest => _window?.allowNewEvent ?? true;

  bool get isLoadingNewer => _loadingNewer;

  /// [historyStalled], for [loadNewer].
  bool get newerStalled =>
      _newerFailed || _newerPagesWithoutRows >= _maxPagesWithoutRows;

  /// The row [window] was laid out from: rows before it were loaded later,
  /// and grow the list at its newest end without moving what is on screen.
  int get windowAnchorIndex {
    final anchor = _windowAnchor;
    if (anchor == null) return 0;
    final index = indexNearEvent(anchor);
    return index < 0 ? 0 : index;
  }

  /// Whether fetching older messages stopped by itself: the last page failed,
  /// or many pages in a row brought nothing that is drawn. The list then
  /// offers a button instead of a spinner nothing would ever end.
  bool get historyStalled =>
      _lastLoadFailed || _pagesWithoutRows >= _maxPagesWithoutRows;

  /// Who else has read up to each message row, by row key. A row nobody's
  /// receipt lands on is absent.
  Map<String, List<ReadMark>> get readMarks => _readMarks;

  /// The SDK timeline, for what is aggregated onto an event — poll votes.
  /// Null until the room has opened.
  Timeline? get timeline => _timeline;

  /// The room's newest messages, also while [window] is shown.
  Timeline? get liveTimeline => _live;

  /// The timeline that knows what refers to [eventId]: [window] for a message
  /// in it, the newest messages for everything else (threads, pins).
  Timeline? timelineOf(String eventId) {
    final window = _window;
    return window != null && window.events.any((e) => e.eventId == eventId)
        ? window
        : _live;
  }

  /// The rows of the newest messages, also while [window] is shown.
  List<TimelineItem> get liveItems {
    final live = _live;
    if (_window == null || live == null) return _items;
    return buildTimelineItems(
      live,
      display: _display,
      showDeleted: _showDeleted,
    );
  }

  Future<void> start() async {
    try {
      if (client case HardlineClient(isReplacingRooms: true)) {
        final room = await _roomToSendIn();
        // Not while a sync is stored: the store would remember what is not in
        // it yet as missing.
        if (room != null) await client.database.transaction(room.postLoad);
        if (_disposed) return;
      }
      final room = client.getRoomById(roomId);
      if (room == null) {
        throw StateError('Room $roomId is not in the local store');
      }

      // Before the timeline's own subscriptions, so that a rebuild for a
      // deletion already knows of it.
      _deletionSub = client.onTimelineEvent.stream.listen((event) {
        if (event.roomId == roomId) _noteDeletion(event);
      });

      final timeline = await room.getTimeline(
        limit: _pageSize,
        onUpdate: _onTimelineChanged,
        onInsert: (_) => _onTimelineChanged(),
        onChange: (_) => _onTimelineChanged(),
        onRemove: (_) => _onTimelineChanged(),
        onNewEvent: _onTimelineChanged,
      );

      // The user can select another room while getTimeline() is awaiting, by
      // which point this controller is already disposed. The Timeline
      // constructor has *already* attached its subscriptions, so they have to
      // be torn down here — ref.onDispose ran before this object existed and
      // cannot do it.
      if (_disposed) {
        timeline.cancelSubscriptions();
        return;
      }

      _live = timeline;
      _status = TimelineStatus.ready;
      _noteUnsent();
      _receiptSub = client.onSync.stream.listen(_onSync);
      _keySub = room.onSessionKeyReceived.stream.listen((sessionId) {
        _keysArrived.add(sessionId);
        final window = _window;
        if (window != null) unawaited(_decryptIn(window, {sessionId}));
        unawaited(_decryptBeside(timeline, {sessionId}));
      });
      _listenForSecrets();
      if (client case final HardlineClient client) {
        _encryptionSub = client.onEncryptionStarted.listen(
          (_) => unawaited(_onEncryptionStarted()),
        );
      }
      await _unlock(timeline, timeline.events);
      if (_disposed) return;
      _rebuildItems();
      notifyListeners();

      if (timeline.events.length < _minEventsForViewport &&
          timeline.canRequestHistory) {
        await loadMore();
      }
    } catch (error, stack) {
      if (_disposed) return;
      debugPrint('Could not open timeline for $roomId: $error\n$stack');
      _error = error;
      _status = TimelineStatus.error;
      notifyListeners();
    }
  }

  void _noteDeletion(Event event) {
    if (event.type != EventTypes.Redaction) return;
    final target = event.redacts ?? event.content.tryGet<String>('redacts');
    if (target == null) return;
    _deletions[target] = event;
    // What came from history the SDK does not find there.
    if (_live case final live?) {
      if (_aggregatedIn(live, target) case final related?) {
        live.removeAggregatedEvent(related);
      }
    }
  }

  void _onTimelineChanged() {
    // Callbacks can still fire between cancelSubscriptions() and the stream
    // actually detaching, and notifyListeners() asserts after dispose.
    if (_disposed) return;
    _noteUnsent();
    if (_folding) return;
    // Rows from history stay as they are; what is newest still changed.
    if (_window == null) _rebuildItems();
    notifyListeners();
  }

  bool _showDeleted = true;

  /// Whether deleted messages keep a row (Settings › Chat). Set by the list
  /// while it builds, so it recomputes the rows without notifying: the
  /// caller reads [items] right after.
  set showDeleted(bool show) {
    if (show == _showDeleted) return;
    _showDeleted = show;
    _rebuildItems();
  }

  void _rebuildItems() {
    // The first sync cut the timeline short. Another one takes its place, and
    // goes on where this one was read.
    if (client case HardlineClient(
      isReplacingRooms: true,
      isLoadingAnew: false,
    )) {
      return;
    }
    if (_window case final window?) {
      _deleteIn(window);
      _shareThreadRoots(window);
    }
    for (final MapEntry(key: id, value: root) in _roots.entries) {
      final deletion = _deletions[id];
      if (deletion != null && !root.redacted) root.setRedactionEvent(deletion);
    }
    final timeline = _timeline;
    _items = timeline == null
        ? const []
        : buildTimelineItems(
            timeline,
            display: _display,
            showDeleted: _showDeleted,
          );
    _rebuildReadMarks();
  }

  void _rebuildReadMarks() {
    final timeline = _timeline;
    if (timeline == null) {
      _readMarks = const {};
      return;
    }
    final rows = <String>{
      for (final item in _items)
        if (item is MessageItem) item.key,
    };
    final order = [for (final event in timeline.events) event.eventId];
    _readMarks = placeReadMarks(
      events: [
        for (final id in order)
          (eventId: id, rowKey: rows.contains(id) ? id : null),
      ],
      receipts: othersReceipts(timeline.room, order),
    );
  }

  /// What is not sent yet, or could not be, of the newest messages.
  List<Event> _unsent = const [];

  void _noteUnsent() => _unsent = [
    for (final event in _live?.events ?? const <Event>[])
      if (!event.status.isSent) event,
  ];

  /// Puts back [_unsent]. The SDK drops it as well when a sync leaves a gap, as
  /// the first one after ignoring somebody does.
  void _keepUnsent() {
    final live = _live;
    if (live == null) return;
    final shown = {
      for (final event in live.events) ...[event.eventId, event.transactionId],
    };
    final missing = [
      for (final event in _unsent)
        if (!shown.contains(event.transactionId ?? event.eventId)) event,
    ];
    if (missing.isEmpty) return;
    live.events.insertAll(0, missing);
    if (_window == null) _rebuildItems();
    notifyListeners();
  }

  /// Redraws when a sync carried receipts for this room.
  ///
  /// `onSync` fires after the SDK has folded them into `Room.receiptState`, so
  /// reading that here sees the new state.
  void _onSync(SyncUpdate sync) {
    if (_disposed) return;
    if (_backupPending && !DateTime.now().isBefore(_backupRetry!)) {
      unawaited(_askBackup());
    }
    // The SDK drops what it has loaded when a sync leaves a gap. The window
    // keeps its messages up to the gap, which [loadNewer] then fills.
    final arrived = sync.rooms?.join?[roomId]?.timeline;
    if (arrived?.limited ?? false) _keepUnsent();
    if (_window case final window?
        when reachesNewest && (arrived?.limited ?? false)) {
      // What came in pages has no gap before it, and [loadNewer] goes on
      // after it.
      final after = {...?arrived?.events?.map((event) => event.eventId)}
        ..removeAll(_paged[window] ?? const {});
      window.events.removeWhere(
        (event) => after.contains(event.eventId) || !event.status.isSynced,
      );
      window.allowNewEvent = false;
      _rebuildItems();
      notifyListeners();
    }
    if (_forgetChanged(sync.rooms?.join?[roomId]?.timeline?.events)) {
      notifyListeners();
    }
    final ephemeral = sync.rooms?.join?[roomId]?.ephemeral;
    if (ephemeral == null ||
        !ephemeral.any((event) => event.type == 'm.receipt')) {
      return;
    }
    _rebuildReadMarks();
    notifyListeners();
  }

  /// Forgets what [fetchEvent] found of a message that [events] delete or
  /// edit, so that the next look fetches it as it is now. True if any.
  bool _forgetChanged(List<MatrixEvent>? events) {
    if (events == null || _found.isEmpty) return false;
    var forgot = false;
    for (final event in events) {
      final relation = event.content.tryGetMap<String, Object?>('m.relates_to');
      final String? target;
      if (event.type == EventTypes.Redaction) {
        target = event.redacts ?? event.content.tryGet<String>('redacts');
      } else if (relation?['rel_type'] == RelationshipTypes.edit) {
        target = relation?['event_id'] as String?;
      } else {
        target = null;
      }
      if (target == null) continue;
      if (_found.containsKey(target)) {
        _forget(target);
        forgot = true;
      } else if (event.type == EventTypes.Redaction) {
        // Perhaps an edit of a message found earlier, which then shows its
        // older text again. Which one is not known here: every message shown
        // edited is fetched afresh.
        final edited = [
          for (final MapEntry(key: id, value: shown) in _found.entries)
            if (!identical(shown, _foundOriginals[id])) id,
        ];
        edited.forEach(_forget);
        forgot |= edited.isNotEmpty;
      }
    }
    return forgot;
  }

  void _forget(String eventId) {
    _found.remove(eventId);
    _foundOriginals.remove(eventId);
    _fetched.remove(eventId);
  }

  /// The newest event a read receipt may point at, or null if there is none.
  ///
  /// Skips local echoes. Until the server has accepted a message its "event id"
  /// is the transaction id we invented, and a receipt for one of those is
  /// rejected — so the newest row on screen is regularly not the newest thing
  /// that can be marked read.
  String? get newestSyncedEventId {
    final timeline = _live;
    if (timeline == null) return null;
    // From the events rather than the rows: a message in a thread has no row
    // in the room's list, yet the room is not read until it is.
    for (final event in timeline.events) {
      if (!event.status.isSent) continue;
      final relation = event.relationshipType;
      if (relation == RelationshipTypes.edit ||
          relation == RelationshipTypes.reaction) {
        continue;
      }
      if (event.redacted || !isRenderableType(event.type)) continue;
      return event.eventId;
    }
    return null;
  }

  /// Where [eventId] sits in [items], or -1 if it is not loaded.
  ///
  /// Index into the *display* rows, not the timeline's events: the two differ
  /// by the date separators, and a caller scrolling to a row needs the former.
  int indexOfEvent(String eventId) =>
      _items.indexWhere((item) => item.key == eventId);

  /// [indexOfEvent], or for an event that has no row of its own (a reaction,
  /// a hidden membership change) the row of the nearest older message, else
  /// of the nearest newer one; the other way round with [newerFirst]. -1 if
  /// the event is not loaded.
  int indexNearEvent(String eventId, {bool newerFirst = false}) {
    final own = indexOfEvent(eventId);
    if (own >= 0) return own;
    return _rowBeside(eventId, newer: newerFirst) ??
        _rowBeside(eventId, newer: !newerFirst) ??
        -1;
  }

  /// Whether another page in that direction could still give [eventId] a row
  /// to stand for it: it is loaded, but nothing on that side is drawn.
  bool lacksRowBeside(String eventId, {required bool newer}) =>
      indexOfEvent(eventId) < 0 &&
      (_timeline?.events.any((event) => event.eventId == eventId) ?? false) &&
      _rowBeside(eventId, newer: newer) == null;

  int? _rowBeside(String eventId, {required bool newer}) {
    final events = _timeline?.events;
    if (events == null) return null;
    final at = events.indexWhere((event) => event.eventId == eventId);
    if (at < 0) return null;
    final rows = {
      for (final (index, item) in _items.indexed)
        if (item is! DateSeparatorItem) item.key: index,
    };
    final step = newer ? -1 : 1;
    for (var i = at + step; i >= 0 && i < events.length; i += step) {
      if (rows[events[i].eventId] case final index?) return index;
    }
    return null;
  }

  /// The message [eventId] names, as it should be drawn — newest edit applied.
  ///
  /// For the quote above a reply. Answers at once when the event is loaded;
  /// otherwise null, and [fetchEvent] goes to the store or the server.
  Event? loadedDisplayEvent(String eventId) {
    for (final timeline in {?_window, ?_live}) {
      for (final event in timeline.events) {
        if (event.eventId == eventId && !_outdated(event)) {
          return event.getDisplayEvent(timeline);
        }
      }
    }
    return null;
  }

  /// Whether [event] still has the text it had before it was deleted; see
  /// [_deleteIn].
  bool _outdated(Event event) =>
      !event.redacted && _deletions.containsKey(event.eventId);

  /// Futures rather than events, so that a quote rebuilt while its request is
  /// still in flight waits on the same request instead of starting another.
  final _fetched = <String, Future<Event?>>{};

  /// What [fetchEvent] has found so far, for code that cannot wait.
  final _found = <String, Event>{};

  /// The events behind [_found], as first sent.
  final _foundOriginals = <String, Event>{};

  /// [eventId] as far as it is known without asking: in the loaded timeline,
  /// or fetched earlier.
  Event? knownEvent(String eventId) =>
      loadedDisplayEvent(eventId) ?? _found[eventId];

  /// [eventId] as first sent, without its edits, as far as it is known
  /// without asking. What a reply, a thread and the timestamp go by; the
  /// edited form from [knownEvent] is only for what is drawn.
  Event? knownOriginal(String eventId) {
    for (final timeline in {?_window, ?_live}) {
      for (final event in timeline.events) {
        if (event.eventId == eventId && !_outdated(event)) return event;
      }
    }
    return _foundOriginals[eventId];
  }

  /// Fetches a message that is not in the loaded timeline.
  ///
  /// Through `Timeline.getEventById`, which asks the local store first and
  /// decrypts what the server returns. A failure resolves to null — a reply
  /// whose quote cannot be found is still a readable message.
  Future<Event?> fetchEvent(String eventId) {
    final timeline = _live;
    if (timeline == null) return Future.value();
    return _fetched.putIfAbsent(eventId, () async {
      try {
        final event = await _readable(await timeline.getEventById(eventId));
        if (event == null || _disposed) return event;
        final shown = event.getDisplayEvent(timeline);
        _foundOriginals[eventId] = event;
        _found[eventId] = shown;
        return shown;
      } catch (error) {
        debugPrint('Could not fetch $eventId in $roomId: $error');
        _forgetLater(_fetched, eventId, error);
        return null;
      }
    });
  }

  static Future<Event?> _readable(Event? event) async =>
      event == null ? null : readableEvent(event);

  /// Lets a failed lookup in [cache] be tried again, but not at once.
  ///
  /// A refusal from the server (403 for history from before you joined, 404)
  /// stays: asking again gives the same answer. Anything else may be the
  /// network, so it is forgotten after a pause. Not straight away: the quote
  /// and the pinned banner ask from `build`, and every rebuild would send
  /// another request and flash "Loading…" again.
  void _forgetLater(
    Map<String, Future<Event?>> cache,
    String eventId,
    Object error,
  ) {
    final status = error is MatrixException ? error.response?.statusCode : null;
    if (status != null && status >= 400 && status < 500 && status != 429) {
      return;
    }
    Timer(_retryFailedFetchAfter, () {
      if (!_disposed) cache.remove(eventId);
    });
  }

  static const _retryFailedFetchAfter = Duration(seconds: 30);

  /// Thread roots as first sent, by id, once found.
  final _roots = <String, Event>{};

  /// Thread roots being looked up, so a rebuild waits on the same request.
  final _rootRequests = <String, Future<Event?>>{};

  /// The root of the thread [rootId] as first sent, if it is at hand.
  Event? threadRoot(String rootId) {
    for (final timeline in {?_window, ?_live}) {
      for (final event in timeline.events) {
        if (event.eventId == rootId) return event;
      }
    }
    return _roots[rootId];
  }

  /// Fetches the root of [rootId] and every message in its thread.
  ///
  /// The messages land in the timeline's aggregation, where the ones that
  /// arrive later by sync go too; [threadItems] reads them from there.
  Future<void> loadThread(String rootId) async {
    final timeline = _live;
    if (timeline == null) return;
    _openedThreads.add(rootId);
    if (threadRoot(rootId) == null) {
      final root = await _rootRequests.putIfAbsent(rootId, () async {
        try {
          return await _readable(await timeline.getEventById(rootId));
        } catch (error) {
          debugPrint('Could not fetch the thread root $rootId: $error');
          _forgetLater(_rootRequests, rootId, error);
          return null;
        }
      });
      if (_disposed) return;
      if (root != null) _roots[rootId] = root;
    }
    try {
      await timeline.fetchAggregatedEvents(rootId, RelationshipTypes.thread);
    } catch (error) {
      debugPrint('Could not load the thread $rootId: $error');
    }
    if (_disposed) return;
    _requestKeys([
      ...?timeline.aggregatedEvents[rootId]?[RelationshipTypes.thread],
    ]);
    unawaited(_decryptBeside(timeline, _keysArrived));
    // The aggregation only reports a change for a root that is loaded.
    _rebuildItems();
    notifyListeners();
  }

  /// The thread under [rootId] as display rows, newest first, the root last.
  /// Empty until the root is at hand.
  List<TimelineItem> threadItems(String rootId) {
    final timeline = _live;
    final root = threadRoot(rootId);
    if (timeline == null || root == null) return const [];
    return buildThreadItems(
      timeline,
      root,
      display: _display,
      showDeleted: _showDeleted,
    );
  }

  /// The thread [eventId] is in, when it is loaded and in one.
  String? threadRootOfLoaded(String eventId) {
    for (final timeline in {?_window, ?_live}) {
      for (final event in timeline.events) {
        if (event.eventId == eventId) return threadRootIdOf(event);
      }
    }
    return null;
  }

  /// The newest message in the thread [rootId], or the root when it has
  /// none: what a new message in the thread falls back to replying to.
  String? _threadLastEventId(String? rootId) {
    if (rootId == null) return null;
    final timeline = _live;
    if (timeline == null) return rootId;
    final replies = threadRepliesIn(
      timeline,
      rootId,
    ).where((event) => event.status.isSent);
    return replies.isEmpty ? rootId : replies.last.eventId;
  }

  /// Loads an older page. Safe to call repeatedly; overlapping calls are
  /// ignored.
  ///
  /// [resume] is for the user asking for more after the history stalled
  /// ([historyStalled]); without it a stalled history is left alone.
  Future<void> loadMore({bool resume = false}) async {
    final timeline = _timeline;
    if (timeline == null ||
        _loadingMore ||
        timeline.isRequestingHistory ||
        !canLoadMore) {
      return;
    }
    // The store is empty, and the server would be asked for what came before
    // everything that was in it.
    if (!identical(timeline, _window)) {
      if (client case HardlineClient(isReplacingRooms: true)) return;
    }
    if (resume) {
      _lastLoadFailed = false;
      _pagesWithoutRows = 0;
    } else if (historyStalled) {
      return;
    }

    final rowsBefore = _items.length;
    _loadingMore = true;
    notifyListeners();
    var failed = false;
    try {
      if (identical(timeline, _window)) {
        await _loadPage(timeline, Direction.b);
      } else {
        final known = {for (final event in timeline.events) event.eventId};
        await timeline.requestHistory(historyCount: _pageSize);
        await _unlock(timeline, [
          for (final event in timeline.events)
            if (!known.contains(event.eventId)) event,
        ]);
      }
    } catch (error) {
      debugPrint('Could not load more history for $roomId: $error');
      failed = true;
    }
    // Something else may be shown by now, with a state of its own.
    if (_disposed || !identical(timeline, _timeline)) return;
    _loadingMore = false;
    _lastLoadFailed = failed;
    _rebuildItems();
    if (identical(timeline, _window)) {
      unawaited(_decryptIn(timeline, _keysArrived));
    }
    if (!failed) {
      _pagesWithoutRows = _items.length > rowsBefore
          ? 0
          : _pagesWithoutRows + 1;
    }
    notifyListeners();
  }

  /// Loads the page after [window]'s newest message, until it meets the
  /// newest messages. The counterpart of [loadMore] while history far back
  /// is shown; does nothing otherwise.
  Future<void> loadNewer({bool resume = false}) async {
    final window = _window;
    if (window == null || reachesNewest || _loadingNewer) return;
    if (resume) {
      _newerFailed = false;
      _newerPagesWithoutRows = 0;
    } else if (newerStalled) {
      return;
    }

    final rowsBefore = _items.length;
    _loadingNewer = true;
    notifyListeners();
    var failed = false;
    var atEnd = false;
    try {
      atEnd = await _loadPage(window, Direction.f);
      // A sync with a gap may have come in meanwhile: what the server has
      // after this page was not there yet when it was asked.
      if (atEnd && identical(window, _window) && !_joinNewest(window)) {
        atEnd = await _loadPage(window, Direction.f);
      }
    } catch (error) {
      debugPrint('Could not load newer messages for $roomId: $error');
      failed = true;
    }
    if (_disposed || !identical(window, _window)) return;
    _loadingNewer = false;
    _newerFailed = failed;
    if (!failed && !_joinNewest(window) && atEnd) {
      // The server has nothing newer, yet nothing in common with what the
      // sync delivered: there is a gap that cannot be closed from here.
      _leaveWindow();
      return;
    }
    _rebuildItems();
    if (!failed) {
      _newerPagesWithoutRows = _items.length > rowsBefore
          ? 0
          : _newerPagesWithoutRows + 1;
    }
    unawaited(_decryptIn(window, _keysArrived));
    notifyListeners();
  }

  /// The messages of a window that the server sent as history, not by sync.
  final _paged = Expando<Set<String>>();

  /// Adds the page before or after what [window] holds. True if the server
  /// has nothing further in that [direction].
  ///
  /// Not by [Timeline.requestHistory]: at the end of either direction that
  /// takes the window to have reached the newest messages, which only
  /// [_joinNewest] can tell.
  Future<bool> _loadPage(Timeline window, Direction direction) async {
    final back = direction == Direction.b;
    final chunk = window.chunk;
    final page = await client.getRoomEvents(
      roomId,
      direction,
      from: back ? chunk.prevBatch : chunk.nextBatch,
      limit: _pageSize,
      filter: _pageFilter,
    );
    final known = {for (final event in window.events) event.eventId};
    _paged[window]?.addAll(page.chunk.map((event) => event.eventId));
    // A sync with a gap may have left these out.
    for (final event in page.chunk) {
      if (event.type == EventTypes.Redaction) {
        _noteDeletion(Event.fromMatrixEvent(event, window.room));
      }
    }
    final events = [
      for (final event in page.chunk)
        if (known.add(event.eventId)) Event.fromMatrixEvent(event, window.room),
    ];
    final atEnd = page.end == null || page.end == page.start;
    if (back) {
      chunk.prevBatch = atEnd ? '' : page.end!;
      window.events.addAll(events);
    } else {
      if (!atEnd) chunk.nextBatch = page.end!;
      window.events.insertAll(0, events.reversed);
    }
    unawaited(_loadSenders(window, events));
    final added = {for (final event in events) event.eventId};
    await _completeEvents(window, (event) => added.contains(event.eventId));
    return atEnd;
  }

  static final _pageFilter = jsonEncode(
    StateFilter(lazyLoadMembers: true).toJson(),
  );

  /// Looks up who wrote [events], for people whose name is not at hand: the
  /// SDK does it as well, but nothing redraws the rows when it is done. Not
  /// taken from what the server sends with a page, which is as old as that.
  Future<void> _loadSenders(Timeline window, Iterable<Event> events) async {
    final room = window.room;
    bool unknown(String userId) =>
        room.getState(EventTypes.RoomMember, userId) == null;
    final missing = {
      for (final event in events)
        if (unknown(event.senderId)) event.senderId,
    };
    if (missing.isEmpty) return;
    await Future.wait([
      for (final userId in missing)
        () async {
          try {
            final stored = await client.database.getUser(userId, room);
            if (stored != null) {
              if (unknown(userId)) room.setState(stored);
            } else {
              await room.requestUser(userId, ignoreErrors: true);
            }
          } catch (error) {
            debugPrint('Could not look up $userId in $roomId: $error');
          }
        }(),
    ]);
    if (_disposed || !identical(window, _window)) return;
    _rebuildItems();
    notifyListeners();
  }

  /// Decrypts the [wanted] messages of [window], and adds what belongs to
  /// them: poll votes and what [_foldIn] finds.
  Future<void> _completeEvents(
    Timeline window,
    bool Function(Event event) wanted,
  ) async {
    await _decryptEvents(window, wanted);
    if (_disposed) return;
    _requestKeys(_lockedIn(window).where(wanted));
    final events = window.events.where(wanted).toList();
    await _loadVotes(window, events);
    await _foldIn(window, events);
  }

  /// Fetches the votes of the polls among [events], each only once.
  Future<void> _loadVotes(Timeline window, List<Event> events) => Future.wait([
    for (final event in events)
      if (event.type == PollEventContent.startType)
        window.fetchAggregatedEvents(
          event.eventId,
          RelationshipTypes.reference,
        ),
  ]);

  /// Puts what [_live] has beyond [window] on top of it, once the two
  /// overlap; from then on [window] receives new messages itself. False if
  /// they do not overlap yet.
  ///
  /// By overlap rather than by the server saying there is nothing newer: a
  /// message arriving by sync during that last request would be lost.
  bool _joinNewest(Timeline window) {
    final live = _live;
    if (live == null) return false;
    final known = {for (final event in window.events) event.eventId};
    final shared = live.events.indexWhere(
      (event) => event.status.isSynced && known.contains(event.eventId),
    );
    if (shared < 0) return false;
    final newer = [
      for (final event in live.events.take(shared))
        if (!known.contains(event.eventId)) event,
    ];
    window.events.insertAll(0, newer);
    for (final event in newer) {
      window.addAggregatedEvent(event);
    }
    window.allowNewEvent = true;
    return true;
  }

  /// Shows the history around [eventId], fetched from the server, in place of
  /// the newest messages.
  ///
  /// For a message too far back to page to: what lies in between is neither
  /// fetched nor stored. [loadMore] and [loadNewer] go on from there in both
  /// directions, [showNewest] goes back.
  ///
  /// The room can be in two lists at once (a call's chat beside the room).
  /// They show the same rows, so both follow a jump and both go back when
  /// one does; asking for the same message again joins the request under way.
  Future<AroundResult> openAround(String eventId) {
    if (_opening case (:final id, :final request, :final result)?
        when id == eventId && request == _showRequest) {
      return result;
    }
    final result = _openAround(eventId);
    final opening = (id: eventId, request: _showRequest, result: result);
    _opening = opening;
    // Asked for once more later on, it is fetched again.
    unawaited(
      result.whenComplete(() {
        if (_opening == opening) _opening = null;
      }),
    );
    return result;
  }

  ({String id, int request, Future<AroundResult> result})? _opening;

  Future<AroundResult> _openAround(String eventId) async {
    final room = client.getRoomById(roomId);
    if (room == null || _live == null) return AroundResult.unreachable;
    final request = ++_showRequest;

    bool superseded() => _disposed || request != _showRequest;

    final Timeline opened;
    try {
      // Not by [Room.getTimeline]: a key that arrives while that is still at
      // work stores the message it reads. The store holds the newest stretch
      // of the room only, and a message from far back does not belong there.
      final around = await client.getEventContext(
        roomId,
        eventId,
        limit: _pageSize,
        filter: _pageFilter,
      );
      if (superseded()) return AroundResult.superseded;
      final chunk = TimelineChunk(
        prevBatch: around.start ?? '',
        nextBatch: around.end ?? '',
        events: [
          for (final event in [
            ...?around.eventsAfter?.reversed,
            ?around.event,
            ...?around.eventsBefore,
          ])
            Event.fromMatrixEvent(event, room),
        ],
      );
      // The server gave no way on from here, in one direction or the other.
      if (chunk.nextBatch.isEmpty ||
          (chunk.prevBatch.isEmpty &&
              chunk.events.lastOrNull?.type != EventTypes.RoomCreate) ||
          !chunk.events.any((event) => event.eventId == eventId)) {
        return AroundResult.unreachable;
      }
      // Called from within the constructor already.
      Timeline? shown;
      var queued = false;
      void onChanged() {
        if (_folding || queued || shown == null) return;
        // Once for all that changes in one go, like a page of votes.
        queued = true;
        scheduleMicrotask(() {
          queued = false;
          if (_disposed || !identical(shown, _window)) return;
          _rebuildItems();
          notifyListeners();
        });
      }

      opened = shown = Timeline(
        room: room,
        chunk: chunk,
        onUpdate: onChanged,
        onInsert: (_) => onChanged(),
        onChange: (_) => onChanged(),
        onRemove: (_) => onChanged(),
      );
      // The storing, its own handling of a sync with a gap, which empties
      // it, and older messages that something else in the app loads.
      unawaited(opened.sessionIdReceivedSub?.cancel());
      unawaited(opened.historySub?.cancel());
      unawaited(opened.roomSub?.cancel());
    } on MatrixException catch (error) {
      debugPrint('Could not open $roomId around $eventId: $error');
      final refused =
          const {'M_NOT_FOUND', 'M_FORBIDDEN'}.contains(error.errcode) &&
          !await isStored(eventId);
      if (superseded()) return AroundResult.superseded;
      return refused ? AroundResult.refused : AroundResult.unreachable;
    } catch (error) {
      debugPrint('Could not open $roomId around $eventId: $error');
      return superseded() ? AroundResult.superseded : AroundResult.unreachable;
    }

    try {
      await _completeEvents(opened, (_) => true);
    } catch (error) {
      debugPrint('Could not read $roomId around $eventId: $error');
      opened.cancelSubscriptions();
      return superseded() ? AroundResult.superseded : AroundResult.unreachable;
    }
    if (superseded()) {
      opened.cancelSubscriptions();
      return AroundResult.superseded;
    }

    _closeWindow();
    _window = opened;
    _paged[opened] = {for (final event in opened.events) event.eventId};
    _windowAnchor = opened.events.first.eventId;
    _watchWindow(opened);
    _joinNewest(opened);
    _rebuildItems();
    notifyListeners();
    unawaited(_decryptIn(opened, _keysArrived));
    unawaited(_loadReactions(opened, eventId));
    unawaited(_loadSenders(opened, List.of(opened.events)));
    return AroundResult.opened;
  }

  /// Whether the store has [eventId], also when the server no longer does.
  Future<bool> isStored(String eventId) async {
    final room = client.getRoomById(roomId);
    if (room == null) return false;
    try {
      return await client.database.getEventById(eventId, room) != null;
    } catch (error) {
      debugPrint('Could not look up $eventId in the store: $error');
      return false;
    }
  }

  /// Fetches the reactions to [eventId]. Servers send edits along with a
  /// message but not reactions, and one sent much later is in no page near
  /// it. One request per message, so only for the one that was asked for.
  Future<void> _loadReactions(Timeline window, String eventId) async {
    try {
      await window.fetchAggregatedEvents(eventId, RelationshipTypes.reaction);
    } catch (error) {
      debugPrint('Could not fetch the reactions to $eventId: $error');
    }
  }

  /// Drops what [openAround] is still loading, unless that is [except], and
  /// leaves what is shown.
  void cancelOpening({String? except}) {
    if (except != null &&
        _opening?.id == except &&
        _opening?.request == _showRequest) {
      return;
    }
    _showRequest++;
  }

  /// Goes back to the newest messages from [openAround].
  void showNewest() {
    cancelOpening();
    _leaveWindow();
  }

  /// [showNewest], but a jump under way goes on.
  void _leaveWindow() {
    if (_disposed || _window == null) return;
    _closeWindow();
    _rebuildItems();
    notifyListeners();
  }

  void _closeWindow() {
    for (final sub in _windowSubs) {
      unawaited(sub.cancel());
    }
    _windowSubs.clear();
    // An edit begun there goes by the edits before it.
    if (_window case final window?) {
      _share(
        window,
        [for (final event in window.events) event.eventId],
        const [RelationshipTypes.edit],
      );
    }
    // An open thread still shows its root.
    for (final event in _window?.events ?? const <Event>[]) {
      if (_openedThreads.contains(event.eventId)) {
        _roots[event.eventId] = event;
      }
    }
    _window?.cancelSubscriptions();
    _window = null;
    _windowAnchor = null;
    // A page still on its way belongs to what was shown before.
    _loadingMore = false;
    _lastLoadFailed = false;
    _pagesWithoutRows = 0;
    _loadingNewer = false;
    _newerFailed = false;
    _newerPagesWithoutRows = 0;
  }

  /// Whether [_foldIn] is at work, whose many small changes are one redraw.
  bool _folding = false;

  /// Adds what is known about [events], just loaded into [window]: the edits
  /// and reactions among them, the newest edit the server bundled with each,
  /// and what arrived by sync since the room was opened. The SDK does the
  /// first only for the page a timeline starts with.
  Future<void> _foldIn(Timeline window, List<Event> events) async {
    final edits = <Event>[];
    for (final event in List.of(events)) {
      final relations = event.unsigned?['m.relations'];
      final bundled = relations is Map
          ? relations[RelationshipTypes.edit]
          : null;
      // Some servers bundle only the id and the time.
      if (bundled is! Map || bundled['content'] is! Map) continue;
      try {
        var edit = Event.fromJson(
          Map<String, Object?>.from(bundled),
          window.room,
        );
        if (edit.type == EventTypes.Encrypted) {
          edit = await client.encryption?.decryptRoomEvent(edit) ?? edit;
        }
        edits.add(edit);
      } catch (error) {
        debugPrint('Could not read the edit of ${event.eventId}: $error');
      }
    }
    _folding = true;
    try {
      final live = _live?.aggregatedEvents ?? const {};
      for (final event in [
        ...events,
        ...edits,
        for (final event in events)
          for (final related in {...?live[event.eventId]?.values}) ...related,
      ]) {
        window.addAggregatedEvent(event);
      }
    } finally {
      _folding = false;
    }
  }

  /// Keeps [window] current while it does not take new messages itself: the
  /// SDK ignores everything that arrives until then, also an edit, a deletion
  /// or a reaction to a message that is on screen.
  void _watchWindow(Timeline window) {
    _windowSubs
      ..add(
        client.onTimelineEvent.stream.listen((event) {
          if (event.roomId != roomId || window.allowNewEvent) return;
          if (event.type != EventTypes.Redaction) {
            final target = event.relationshipEventId;
            if (target == null ||
                !window.events.any((e) => e.eventId == target)) {
              return;
            }
            window.addAggregatedEvent(event);
          }
          // Applies deletions as well.
          _rebuildItems();
          notifyListeners();
        }),
      )
      // An edit or a reaction that could not be sent and was given up.
      ..add(
        client.onCancelSendEvent.stream.listen((eventId) {
          final event = _aggregatedIn(window, eventId);
          if (event == null) return;
          window.removeAggregatedEvent(event);
          _rebuildItems();
          notifyListeners();
        }),
      );
  }

  /// Hands the newest messages what [window] knows about the roots of open
  /// threads: a thread is built from those, also once [window] is closed.
  void _shareThreadRoots(Timeline window) =>
      _share(window, _openedThreads, const [
        RelationshipTypes.edit,
        RelationshipTypes.reaction,
        // The votes of a poll.
        RelationshipTypes.reference,
      ]);

  /// Hands [_live] the relations of [types] that [window] has for [eventIds].
  void _share(Timeline window, Iterable<String> eventIds, List<String> types) {
    final live = _live;
    if (live == null) return;
    _folding = true;
    try {
      for (final id in eventIds) {
        final relations = window.aggregatedEvents[id];
        if (relations == null) continue;
        for (final type in types) {
          final known = {
            for (final event in live.aggregatedEvents[id]?[type] ?? <Event>{})
              if (event.type != EventTypes.Encrypted) event.eventId,
          };
          for (final event in relations[type] ?? <Event>{}) {
            // What is still being sent, the newest messages know already.
            if (event.status.isSynced &&
                !known.contains(event.eventId) &&
                !_deletions.containsKey(event.eventId)) {
              live.addAggregatedEvent(event);
            }
          }
        }
      }
    } finally {
      _folding = false;
    }
  }

  /// The lists that are scrolled away from the newest end of [window]. It
  /// closes by itself only when nobody else is reading in it.
  final _readers = <Object>{};

  void setReading(Object list, {required bool reading}) =>
      reading ? _readers.add(list) : _readers.remove(list);

  bool othersReading(Object list) =>
      _readers.any((reader) => !identical(reader, list));

  /// Applies [_deletions] to what [window] holds.
  void _deleteIn(Timeline window) {
    if (_deletions.isEmpty) return;
    _folding = true;
    try {
      for (final event in window.events) {
        final deletion = _deletions[event.eventId];
        if (deletion == null || event.redacted) continue;
        window.removeAggregatedEvent(event);
        // These have no row, and would get one by losing their relation.
        if (const {
          RelationshipTypes.edit,
          RelationshipTypes.reaction,
          RelationshipTypes.thread,
        }.contains(event.relationshipType)) {
          continue;
        }
        event.setRedactionEvent(deletion);
      }
    } finally {
      _folding = false;
    }
    _deleteRelationsIn(window);
  }

  /// Takes deleted edits and reactions out of [timeline]: the SDK only does
  /// that for the ones that are among its messages.
  void _deleteRelationsIn(Timeline? timeline) {
    if (timeline == null) return;
    for (final id in _deletions.keys) {
      if (_aggregatedIn(timeline, id) case final event?) {
        timeline.removeAggregatedEvent(event);
      }
    }
  }

  static Event? _aggregatedIn(Timeline timeline, String eventId) {
    for (final types in timeline.aggregatedEvents.values) {
      for (final events in types.values) {
        for (final event in events) {
          if (event.eventId == eventId) return event;
        }
      }
    }
    return null;
  }

  /// Decrypts what [window] could not read before the keys of [sessions]
  /// came, or everything if that is null.
  Future<void> _decryptIn(Timeline window, Set<String>? sessions) async {
    if (sessions != null && sessions.isEmpty) return;
    final changed = await _decryptEvents(
      window,
      (event) => sessions?.contains(event.content['session_id']) ?? true,
    );
    if (!changed || _disposed || !identical(window, _window)) return;
    _rebuildItems();
    notifyListeners();
    // A poll that has just become one. Its votes redraw it themselves.
    try {
      await _loadVotes(window, List.of(window.events));
    } catch (error) {
      debugPrint('Could not fetch votes in $roomId: $error');
    }
  }

  /// Decrypts what [live] holds beside its messages, such as the replies of a
  /// thread, for the [sessions] whose key came, or all of it if that is null.
  /// The SDK does the messages.
  Future<void> _decryptBeside(Timeline live, Set<String>? sessions) async {
    if (sessions != null && sessions.isEmpty) return;
    final messages = {for (final event in live.events) event.eventId};
    final changed = await _decryptEvents(
      live,
      (event) =>
          (sessions?.contains(event.content['session_id']) ?? true) &&
          !messages.contains(event.eventId),
    );
    if (!changed || _disposed) return;
    _rebuildItems();
    notifyListeners();
  }

  /// Decrypts the locked ones among [events], just loaded into [live]. The
  /// SDK does that for the page a timeline starts with, but takes older ones
  /// from the store as they were when they arrived, even if their key has
  /// come since.
  Future<void> _unlock(Timeline live, Iterable<Event> events) async {
    if (client.encryption == null) return;
    final locked = {
      for (final event in events)
        if (isLocked(event) || isUntried(event)) event.eventId,
    };
    if (locked.isEmpty) return;
    bool wanted(Event event) => locked.contains(event.eventId);
    try {
      await client.database.transaction(
        () => _decryptEvents(live, wanted, store: true),
      );
    } catch (error) {
      // The messages are loaded; they only stay locked.
      debugPrint('Could not decrypt older messages in $roomId: $error');
    }
    if (_disposed) return;
    _requestKeys(_lockedIn(live).where(wanted));
  }

  /// Asks the key backup for what is locked among [events], just loaded. If
  /// that fails, [_askBackup] tries again.
  void _requestKeys(Iterable<Event> events) => unawaited(
    requestFromBackup(events.toList()).then((reached) {
      if (reached || _disposed) return;
      if (_askingBackup) {
        _askAgain = true;
      } else if (!_backupPending) {
        _backupFailed();
      }
    }),
  );

  /// Asks for the keys of everything loaded once the key backup can be
  /// opened. Nothing else would before the room is opened again.
  Future<void> _onSecretStored() async {
    try {
      final open = await client.encryption?.keyManager.isCached() ?? false;
      if (!open || _disposed) return;
    } catch (error) {
      debugPrint('Could not look for the backup key: $error');
      return;
    }
    _backupWait = _firstBackupWait;
    await _askBackup();
  }

  void _listenForSecrets() {
    unawaited(_secretSub?.cancel());
    _secretSub = client.encryption?.ssss.onSecretStored.stream.listen(
      (_) => unawaited(_onSecretStored()),
    );
  }

  /// Reads what came while this app could not decrypt.
  Future<void> _onEncryptionStarted() async {
    _listenForSecrets();
    // Looked up again when they are next shown, see [_readable].
    _fetched.clear();
    _rootRequests.clear();
    for (final cache in [_found, _foundOriginals, _roots]) {
      cache.removeWhere((_, event) => event.type == EventTypes.Encrypted);
    }
    for (final timeline in {?_live, ?_window}) {
      if (identical(timeline, _live)) {
        await _unlock(timeline, timeline.events);
        // Not stored: the store would take them for the room's oldest.
        await _decryptBeside(timeline, null);
      } else {
        await _decryptIn(timeline, null);
      }
      _requestKeys(_lockedIn(timeline));
      if (_disposed) return;
    }
    for (final rootId in _openedThreads.toList()) {
      if (threadRoot(rootId) == null) unawaited(loadThread(rootId));
    }
    _rebuildItems();
    notifyListeners();
  }

  void _backupFailed() {
    _backupPending = true;
    _backupRetry = DateTime.now().add(_backupWait);
    _backupWait *= 2;
    if (_backupWait > _longestBackupWait) _backupWait = _longestBackupWait;
  }

  Future<void> _askBackup() async {
    if (_disposed) return;
    if (_askingBackup) {
      _askAgain = true;
      return;
    }
    _askingBackup = true;
    final reached = await requestFromBackup([
      for (final timeline in {?_window, ?_live}) ..._lockedIn(timeline),
    ]);
    _askingBackup = false;
    if (reached && _askAgain) {
      _askAgain = false;
      return _askBackup();
    }
    _askAgain = false;
    if (reached) {
      _backupPending = false;
      _backupWait = _firstBackupWait;
    } else {
      _backupFailed();
    }
  }

  /// What [timeline] holds undecrypted, edits of its messages included.
  static Iterable<Event> _lockedIn(Timeline timeline) => [
    ...timeline.events,
    for (final types in timeline.aggregatedEvents.values)
      for (final events in types.values) ...events,
  ].where((event) => event.type == EventTypes.Encrypted);

  /// Decrypts the messages in [window] that are [wanted], and the edits of
  /// its messages. They are stored like that only with [store]. True if any
  /// became readable.
  Future<bool> _decryptEvents(
    Timeline window,
    bool Function(Event event) wanted, {
    bool store = false,
  }) async {
    final encryption = client.encryption;
    if (encryption == null) return false;
    var changed = false;
    final locked = {
      for (final event in _lockedIn(window))
        if (wanted(event)) event.eventId: event,
    };
    for (final event in locked.values) {
      final readable = await encryption.decryptRoomEvent(
        event,
        store: store,
        updateType: EventUpdateType.history,
      );
      if (_disposed) return changed;
      // What was not tried before is replaced even so: it is locked now. Others
      // hold the same event, so it is not to be changed itself.
      if (readable.type == EventTypes.Encrypted && !isUntried(event)) continue;
      // Pages may have been added meanwhile.
      final index = window.events.indexWhere((e) => e.eventId == event.eventId);
      if (index >= 0) {
        window.events[index] = readable;
      } else if (_aggregatedIn(window, event.eventId) == null) {
        // Deleted meanwhile.
        continue;
      }
      window.addAggregatedEvent(readable);
      changed = true;
    }
    return changed;
  }

  /// Leaves history far back when a message is sent: it appears among the
  /// newest ones. A message in a thread appears in the thread.
  void _showSent(String? threadRootId) {
    if (threadRootId != null) return;
    returnToNewest();
  }

  /// [showNewest], and ends the jumps under way in every list of the room.
  void returnToNewest() {
    _returns++;
    showNewest();
  }

  /// Counts the calls of [returnToNewest].
  int get returns => _returns;
  int _returns = 0;

  /// Sends a text message.
  ///
  /// The local echo appears synchronously via the timeline's onInsert callback,
  /// so the message shows before the network round trip completes.
  /// [candidates] are the room's members, for turning `@name` into a real
  /// mention. Empty is fine and means the message goes out as plain text.
  ///
  /// [inReplyTo] makes it a reply. It must be the *original* event, since the
  /// relation names its id. [threadRootId] puts the message in that thread.
  Future<void> send(
    String text, {
    List<MentionCandidate> candidates = const [],
    Event? inReplyTo,
    String? threadRootId,
  }) async {
    final body = text.trim();
    if (body.isEmpty) return;

    final room = await _roomToSendIn(command: isSilentCommand(body));
    if (room == null) return;
    inReplyTo = await _readable(inReplyTo);
    _showSent(threadRootId);

    try {
      // A leading slash is a command — /me, /shrug, /myroomnick and the rest
      // of what the SDK understands — and is handed to it whole.
      // A doubled slash is the escape for a message that starts with one.
      if (body.startsWith('/') && !body.startsWith('//')) {
        await room.sendTextEvent(
          spaceMarksFromEmoji(body),
          inReplyTo: inReplyTo,
          threadRootEventId: threadRootId,
          threadLastEventId: _threadLastEventId(threadRootId),
        );
        return;
      }
      final message = body.startsWith('//') ? body.substring(1) : body;

      // `m.mentions` is what actually pings somebody: the homeserver's push
      // rules read it, and a message that merely *says* "@Alice" reaches
      // nobody. The spec also asks a reply to mention whoever it answers, so
      // their client notifies them — never ourselves, since answering your
      // own message is not a reason to ping your other devices.
      final replyee = inReplyTo?.senderId;
      await room.sendEvent(
        textMessageContent(
          message,
          candidates: candidates,
          alsoMention: {
            if (replyee != null && replyee != client.userID) replyee,
          },
        ),
        inReplyTo: inReplyTo,
        threadRootEventId: threadRootId,
        threadLastEventId: _threadLastEventId(threadRootId),
      );
    } catch (error) {
      debugPrint('Could not send message to $roomId: $error');
    }
  }

  /// Replaces the text of [original], one of our own messages, with [text].
  /// For an attachment that is its caption, which an empty [text] removes.
  ///
  /// The local echo of the edit is folded into the message straight away by
  /// the timeline's aggregation, so the row changes before the server answers.
  /// Text identical to what the message already says sends nothing — an edit
  /// event that changes nothing would still mark the message edited. Unless
  /// that text is an edit that could not be sent.
  ///
  /// False if the server does not have the edit.
  Future<bool> edit(
    Event original,
    String text, {
    required String currentText,
    List<MentionCandidate> candidates = const [],
  }) async {
    final body = text.trim();
    final caption = hasEditableCaption(original);
    if (body.isEmpty && !caption) return true;

    final room = await _roomToSendIn();
    if (room == null) return false;

    final timeline = timelineOf(original.eventId);
    final shown = timeline == null
        ? original
        : original.getDisplayEvent(timeline);
    // What did not go out can be sent once more as it is.
    if (body == currentText.trim() && !shown.status.isError) return true;

    // Replaced by this one. They carry this computer's time, and would stay
    // the newest if its clock is ahead of the server's.
    final failed = [
      if (timeline != null)
        for (final edit in original.aggregatedEvents(
          timeline,
          RelationshipTypes.edit,
        ))
          if (edit.status.isError) edit,
    ];

    try {
      final sent = await room.sendEvent(
        editContent(
          caption
              ? captionedContent(
                  // Another client may have replaced it by plain text.
                  hasEditableCaption(shown) ? shown.content : original.content,
                  body,
                  original: original.content,
                  candidates: candidates,
                )
              : textMessageContent(
                  body,
                  candidates: candidates,
                  msgtype: original.messageType,
                ),
          originalEventId: original.eventId,
          previouslyMentioned: _notifiedBy(original, timeline),
        ),
        // Without a caption nothing on the row could say that this is on its
        // way or failed, so it stays until the server has taken it away.
        displayPendingEvent: body.isNotEmpty,
      );
      if (sent == null) return false;
    } catch (error) {
      debugPrint('Could not edit ${original.eventId} in $roomId: $error');
      return false;
    }

    for (final edit in failed) {
      try {
        await edit.cancelSend();
      } catch (error) {
        debugPrint('Could not drop the failed edit ${edit.eventId}: $error');
      }
    }
    return true;
  }

  /// Who [original] or an edit of it in [timeline] has mentioned. Leaves out
  /// edits that did not go out: nobody heard of those.
  Set<String> _notifiedBy(Event original, Timeline? timeline) => {
    ...original.mentions.userIds,
    if (timeline != null)
      for (final edit in original.aggregatedEvents(
        timeline,
        RelationshipTypes.edit,
      ))
        if (edit.senderId == original.senderId && edit.status.isSent) ...{
          ...edit.mentions.userIds,
          // All of them, where the edits before this one are not loaded.
          ...?edit.content
              .tryGetMap<String, Object?>('m.new_content')
              ?.tryGetMap<String, Object?>('m.mentions')
              ?.tryGetList<String>('user_ids'),
        },
  };

  /// Our newest message that can still be edited, as (original, display).
  ///
  /// For the Up arrow in an empty composer. Looks only at what is loaded:
  /// paging back through history to find something to edit would be a
  /// surprising thing for one key press to do.
  ///
  /// Attachments without a caption are passed over: they have no text to
  /// correct, and the key is for the last thing written.
  ///
  /// With [threadRootId], the newest one in that thread.
  ({Event original, Event shown})? newestEditableOwnMessage({
    String? threadRootId,
  }) {
    if (_live == null) return null;
    final items = threadRootId == null ? liveItems : threadItems(threadRootId);
    for (final item in items) {
      if (item is! MessageItem) continue;
      if (!isEditableByMe(item.original)) continue;
      if (hasEditableCaption(item.original) &&
          captionOf(item.event, item.original) == null) {
        continue;
      }
      return (original: item.original, shown: item.event);
    }
    return null;
  }

  /// Reacts to [original] with [key], unless we already have.
  Future<void> react(Event original, String key) async {
    final room = await _roomToSendIn();
    final timeline = timelineOf(original.eventId);
    if (room == null || !original.status.isSent || isHeldBack()) return;
    final pending = (original.eventId, key);
    if (!_reacting.add(pending)) return;
    try {
      if (timeline != null) {
        if (identical(timeline, _window)) {
          // Not for long: the click has nothing to show until then.
          await _loadReactions(
            timeline,
            original.eventId,
          ).timeout(const Duration(seconds: 1), onTimeout: () {});
        }
        final known = reactionsOf(original, timeline);
        if (known.any((reaction) => reaction.key == key && reaction.mine)) {
          return;
        }
      }
      if (isHeldBack()) return;
      await room.sendReaction(original.eventId, key);
    } catch (error) {
      debugPrint('Could not react to ${original.eventId}: $error');
    } finally {
      _reacting.remove(pending);
    }
  }

  /// Adds our reaction with [reaction]'s key, or takes ours back.
  ///
  /// Taking back is a redaction of our reaction event. One still on its way
  /// to the server has no id that can be redacted yet, so a click then does
  /// nothing rather than failing.
  Future<void> toggleReaction(Event original, ReactionSummary reaction) async {
    final mine = reaction.myEventId;
    if (mine == null) return react(original, reaction.key);
    if (!reaction.mySent) return;

    final room = await _roomToSendIn();
    if (room == null) return;
    try {
      await room.redactEvent(mine);
    } catch (error) {
      debugPrint('Could not take back the reaction $mine: $error');
    }
  }

  /// Sends staged attachments, optionally with [caption] as the message text.
  ///
  /// Uses [Room.sendFileEvent] and never [Client.uploadContent]. The latter
  /// uploads *plaintext* — in an encrypted room that silently ships the file to
  /// the server unprotected, and nothing downstream can tell. The SDK's own doc
  /// on uploadContent says to use this method for end-to-end encryption.
  ///
  /// It also hands us, for free: the local echo (a fake sync event at
  /// EventStatus.sending), `fileSendingStatus`, thumbnail generation with
  /// separate thumbnail encryption, the `m.upload.size` pre-check, a retrying
  /// upload loop, the cache write that later makes `Event.sendAgain()` work,
  /// and the transition to EventStatus.error on failure. All of it arrives
  /// through the existing onChange -> notifyListeners path with no new state.
  ///
  /// [inReplyTo] goes on the first event sent — the caption message when there
  /// is one of its own, otherwise the first file — so the batch answers the
  /// message once rather than once per file.
  Future<void> sendFiles(
    List<MatrixFile> files, {
    String caption = '',
    Event? inReplyTo,
    bool replyEach = false,
    String? threadRootId,
  }) => Transfers.instance.sending(() async {
    if (files.isEmpty) return;

    inReplyTo = await _readable(inReplyTo);
    _showSent(threadRootId);

    final text = caption.trim();
    // Reading the files may have taken a while.
    if (!await untilWritable()) return;
    var room = client.getRoomById(roomId)!;

    // MSC2530 attaches a caption to *one* file. With several, putting it on the
    // first makes Element render it under whichever image happens to lead,
    // which reads as a label for that image rather than for the batch. So: one
    // file gets a real caption; several get the text as its own message ahead
    // of them.
    var replyTo = inReplyTo;
    if (text.isNotEmpty && files.length > 1) {
      try {
        await room.sendTextEvent(
          spaceMarksFromEmoji(text),
          inReplyTo: replyTo,
          threadRootEventId: threadRootId,
          threadLastEventId: _threadLastEventId(threadRootId),
        );
        if (!replyEach) replyTo = null;
      } catch (error) {
        debugPrint('Could not send the caption to $roomId: $error');
      }
    }

    for (final file in files) {
      final answering = replyTo;
      if (!replyEach) replyTo = null;
      if (!await untilWritable()) return;
      room = client.getRoomById(roomId)!;
      // Lets the upload be shown with its progress and real name.
      Transfers.instance.expectUpload(
        roomId: roomId,
        name: file.name,
        size: file.bytes.length,
      );
      try {
        await sendingFiles(
          room,
          () => room.sendFileEvent(
            file,
            inReplyTo: answering,
            threadRootEventId: threadRootId,
            threadLastEventId: _threadLastEventId(threadRootId),
            // sendFileEvent spreads extraContent last into the event content, so
            // this overrides 'body' while 'filename' keeps the real file name —
            // exactly the MSC2530 caption shape. Building the content by hand
            // would mean reimplementing the encrypted-file block as well.
            extraContent: text.isNotEmpty && files.length == 1
                ? {'body': text}
                : null,
          ),
        );
      } catch (error) {
        // The SDK has already flipped the local echo to EventStatus.error,
        // which the tile renders with a retry button. Same swallow-and-log as
        // send() above.
        debugPrint('Could not send an attachment to $roomId: $error');
      }
    }
  });

  /// Sends a recorded voice message (MSC3245): an Ogg/Opus `m.audio` with
  /// its duration and waveform, marked so other clients draw a player.
  /// [threadRootId] puts it in that thread.
  Future<void> sendVoiceMessage(
    VoiceDraft draft, {
    Event? inReplyTo,
    String? threadRootId,
  }) => Transfers.instance.sending(() async {
    inReplyTo = await _readable(inReplyTo);
    _showSent(threadRootId);
    if (!await untilWritable()) return;
    final room = client.getRoomById(roomId)!;
    final file = MatrixAudioFile(
      bytes: draft.bytes,
      name: 'Voice message.ogg',
      mimeType: 'audio/ogg',
      duration: draft.duration.inMilliseconds,
    );
    Transfers.instance.expectUpload(
      roomId: roomId,
      name: file.name,
      size: file.bytes.length,
    );
    try {
      await sendingFiles(
        room,
        () => room.sendFileEvent(
          file,
          inReplyTo: inReplyTo,
          threadRootEventId: threadRootId,
          threadLastEventId: _threadLastEventId(threadRootId),
          extraContent: {
            // Element's body; the file name stays "Voice message.ogg".
            'body': 'Voice message',
            ...voiceMessageContent(
              duration: draft.duration,
              waveform: draft.waveform,
            ),
          },
        ),
      );
    } catch (error) {
      // As for files: the local echo carries the error and the retry.
      debugPrint('Could not send a voice message to $roomId: $error');
    }
  });

  /// Sends a sticker from an image pack.
  Future<void> sendSticker({
    required String body,
    required String url,
    Map<String, Object?>? info,
    Event? inReplyTo,
    String? threadRootId,
  }) async {
    final room = await _roomToSendIn();
    if (room == null) return;
    inReplyTo = await _readable(inReplyTo);
    _showSent(threadRootId);
    try {
      await room.sendEvent(
        {'body': body, 'url': url, 'info': info ?? const {}},
        type: EventTypes.Sticker,
        inReplyTo: inReplyTo,
        threadRootEventId: threadRootId,
        threadLastEventId: _threadLastEventId(threadRootId),
      );
    } catch (error) {
      debugPrint('Could not send a sticker to $roomId: $error');
    }
  }

  /// Shares a location ([content] from `locationContent`). Unlike the other
  /// senders this one lets errors through: the composer says when sharing
  /// failed.
  Future<void> sendLocation(
    Map<String, Object?> content, {
    Event? inReplyTo,
    String? threadRootId,
  }) async {
    final room = await _roomToSendIn();
    if (room == null) return;
    inReplyTo = await _readable(inReplyTo);
    _showSent(threadRootId);
    await room.sendEvent(
      content,
      inReplyTo: inReplyTo,
      threadRootEventId: threadRootId,
      threadLastEventId: _threadLastEventId(threadRootId),
    );
  }

  /// Sends an MSC3381 poll: one answer per person, [answers] in order.
  ///
  /// [disclosed] shows the results while the poll runs; otherwise they show
  /// once it has ended.
  Future<void> sendPoll({
    required String question,
    required List<String> answers,
    bool disclosed = false,
    Event? inReplyTo,
    String? threadRootId,
  }) async {
    final room = await _roomToSendIn();
    if (room == null || question.isEmpty || answers.length < 2) return;
    inReplyTo = await _readable(inReplyTo);
    _showSent(threadRootId);

    final body = StringBuffer(question);
    for (final (index, answer) in answers.indexed) {
      body.write('\n${index + 1}. $answer');
    }
    final content = PollEventContent(
      mText: body.toString(),
      pollStartContent: PollStartContent(
        kind: disclosed ? PollKind.disclosed : PollKind.undisclosed,
        maxSelections: 1,
        question: PollQuestion(mText: question),
        answers: [
          for (final (index, answer) in answers.indexed)
            PollAnswer(id: 'option-$index', mText: answer),
        ],
      ),
    ).toJson();
    try {
      await room.sendEvent(
        content,
        type: PollEventContent.startType,
        inReplyTo: inReplyTo,
        threadRootEventId: threadRootId,
        threadLastEventId: _threadLastEventId(threadRootId),
      );
    } catch (error) {
      debugPrint('Could not send the poll to $roomId: $error');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _receiptSub?.cancel();
    _deletionSub?.cancel();
    _keySub?.cancel();
    _secretSub?.cancel();
    _encryptionSub?.cancel();
    // The Timeline holds five live stream subscriptions. Leaking one set per
    // room switch means decryption keeps running for rooms that are closed.
    _closeWindow();
    _live?.cancelSubscriptions();
    _live = null;
    assert(() {
      liveInstanceCount--;
      return true;
    }());
    super.dispose();
  }
}
