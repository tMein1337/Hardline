// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/transfers.dart';

import 'chat_prefs.dart';
import 'mentions.dart';
import 'message_content.dart';
import 'message_grouping.dart';
import 'message_item.dart';
import 'reactions.dart';
import 'threads/thread_summary.dart';
import 'read_receipts.dart';
import 'voice_messages/voice_message_content.dart';
import 'voice_messages/voice_recording.dart';

enum TimelineStatus { loading, ready, error }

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
  }) {
    _display = display;
    assert(() {
      liveInstanceCount++;
      return true;
    }());
  }

  final Client client;
  final String roomId;

  /// Debug-only leak counter. Switching rooms must return this to zero; a
  /// climbing value means `cancelSubscriptions` is being missed somewhere.
  @visibleForTesting
  static int liveInstanceCount = 0;

  Timeline? _timeline;
  bool _disposed = false;
  bool _loadingMore = false;
  bool _lastLoadFailed = false;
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
  bool get isLoadingMore => _loadingMore;
  bool get canLoadMore => _timeline?.canRequestHistory ?? false;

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

  Future<void> start() async {
    try {
      final room = client.getRoomById(roomId);
      if (room == null) {
        throw StateError('Room $roomId is not in the local store');
      }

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

      _timeline = timeline;
      _status = TimelineStatus.ready;
      _receiptSub = client.onSync.stream.listen(_onSync);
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

  void _onTimelineChanged() {
    // Callbacks can still fire between cancelSubscriptions() and the stream
    // actually detaching, and notifyListeners() asserts after dispose.
    if (_disposed) return;
    _rebuildItems();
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

  /// Redraws when a sync carried receipts for this room.
  ///
  /// `onSync` fires after the SDK has folded them into `Room.receiptState`, so
  /// reading that here sees the new state.
  void _onSync(SyncUpdate sync) {
    if (_disposed) return;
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
    final timeline = _timeline;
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

  /// The message [eventId] names, as it should be drawn — newest edit applied.
  ///
  /// For the quote above a reply. Answers at once when the event is loaded;
  /// otherwise null, and [fetchEvent] goes to the store or the server.
  Event? loadedDisplayEvent(String eventId) {
    final timeline = _timeline;
    if (timeline == null) return null;
    for (final event in timeline.events) {
      if (event.eventId == eventId) return event.getDisplayEvent(timeline);
    }
    return null;
  }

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
    final timeline = _timeline;
    if (timeline != null) {
      for (final event in timeline.events) {
        if (event.eventId == eventId) return event;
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
    final timeline = _timeline;
    if (timeline == null) return Future.value();
    return _fetched.putIfAbsent(eventId, () async {
      try {
        final event = await timeline.getEventById(eventId);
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
    final timeline = _timeline;
    if (timeline != null) {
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
    final timeline = _timeline;
    if (timeline == null) return;
    if (threadRoot(rootId) == null) {
      final root = await _rootRequests.putIfAbsent(rootId, () async {
        try {
          return await timeline.getEventById(rootId);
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
    // The aggregation only reports a change for a root that is loaded.
    _rebuildItems();
    notifyListeners();
  }

  /// The thread under [rootId] as display rows, newest first, the root last.
  /// Empty until the root is at hand.
  List<TimelineItem> threadItems(String rootId) {
    final timeline = _timeline;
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
    final timeline = _timeline;
    if (timeline == null) return null;
    for (final event in timeline.events) {
      if (event.eventId == eventId) return threadRootIdOf(event);
    }
    return null;
  }

  /// The newest message in the thread [rootId], or the root when it has
  /// none: what a new message in the thread falls back to replying to.
  String? _threadLastEventId(String? rootId) {
    if (rootId == null) return null;
    final timeline = _timeline;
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
        !timeline.canRequestHistory) {
      return;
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
    try {
      await timeline.requestHistory(historyCount: _pageSize);
      _lastLoadFailed = false;
    } catch (error) {
      debugPrint('Could not load more history for $roomId: $error');
      _lastLoadFailed = true;
    } finally {
      if (!_disposed) {
        _loadingMore = false;
        _rebuildItems();
        if (!_lastLoadFailed) {
          _pagesWithoutRows = _items.length > rowsBefore
              ? 0
              : _pagesWithoutRows + 1;
        }
        notifyListeners();
      }
    }
  }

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

    final room = client.getRoomById(roomId);
    if (room == null) return;

    try {
      // A leading slash is a command — /me, /shrug, /myroomnick and the rest
      // of what the SDK understands — and is handed to it whole.
      // A doubled slash is the escape for a message that starts with one.
      if (body.startsWith('/') && !body.startsWith('//')) {
        await room.sendTextEvent(
          body,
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
  ///
  /// The local echo of the edit is folded into the message straight away by
  /// the timeline's aggregation, so the row changes before the server answers.
  /// Text identical to what the message already says sends nothing — an edit
  /// event that changes nothing would still mark the message edited.
  Future<void> edit(
    Event original,
    String text, {
    required String currentText,
    List<MentionCandidate> candidates = const [],
  }) async {
    final body = text.trim();
    if (body.isEmpty || body == currentText.trim()) return;

    final room = client.getRoomById(roomId);
    if (room == null) return;

    final timeline = _timeline;
    final shown = timeline == null
        ? original
        : original.getDisplayEvent(timeline);

    try {
      await room.sendEvent(
        editContent(
          textMessageContent(
            body,
            candidates: candidates,
            msgtype: original.messageType,
          ),
          originalEventId: original.eventId,
          previouslyMentioned: shown.mentions.userIds.toSet(),
        ),
      );
    } catch (error) {
      debugPrint('Could not edit ${original.eventId} in $roomId: $error');
    }
  }

  /// Our newest message that can still be edited, as (original, display).
  ///
  /// For the Up arrow in an empty composer. Looks only at what is loaded:
  /// paging back through history to find something to edit would be a
  /// surprising thing for one key press to do.
  ///
  /// With [threadRootId], the newest one in that thread.
  ({Event original, Event shown})? newestEditableOwnMessage({
    String? threadRootId,
  }) {
    final timeline = _timeline;
    if (timeline == null) return null;
    final items = threadRootId == null ? _items : threadItems(threadRootId);
    for (final item in items) {
      if (item is! MessageItem) continue;
      if (!isEditableByMe(item.original)) continue;
      return (original: item.original, shown: item.event);
    }
    return null;
  }

  /// Reacts to [original] with [key], unless we already have.
  Future<void> react(Event original, String key) async {
    final room = client.getRoomById(roomId);
    final timeline = _timeline;
    if (room == null || !original.status.isSent) return;
    if (timeline != null &&
        reactionsOf(
          original,
          timeline,
        ).any((reaction) => reaction.key == key && reaction.mine)) {
      return;
    }
    try {
      await room.sendReaction(original.eventId, key);
    } catch (error) {
      debugPrint('Could not react to ${original.eventId}: $error');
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

    final room = client.getRoomById(roomId);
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

    final room = client.getRoomById(roomId);
    if (room == null) return;

    final text = caption.trim();

    // MSC2530 attaches a caption to *one* file. With several, putting it on the
    // first makes Element render it under whichever image happens to lead,
    // which reads as a label for that image rather than for the batch. So: one
    // file gets a real caption; several get the text as its own message ahead
    // of them.
    var replyTo = inReplyTo;
    if (text.isNotEmpty && files.length > 1) {
      try {
        await room.sendTextEvent(
          text,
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
      // Lets the upload be shown with its progress and real name.
      Transfers.instance.expectUpload(
        roomId: roomId,
        name: file.name,
        size: file.bytes.length,
      );
    }

    for (final file in files) {
      final answering = replyTo;
      if (!replyEach) replyTo = null;
      try {
        await room.sendFileEvent(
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
    final room = client.getRoomById(roomId);
    if (room == null) return;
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
      await room.sendFileEvent(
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
    final room = client.getRoomById(roomId);
    if (room == null) return;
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
    final room = client.getRoomById(roomId);
    if (room == null) return;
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
    final room = client.getRoomById(roomId);
    if (room == null || question.isEmpty || answers.length < 2) return;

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
    // The Timeline holds five live stream subscriptions. Leaking one set per
    // room switch means decryption keeps running for rooms that are closed.
    _timeline?.cancelSubscriptions();
    _timeline = null;
    assert(() {
      liveInstanceCount--;
      return true;
    }());
    super.dispose();
  }
}
