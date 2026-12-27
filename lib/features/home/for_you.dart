// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/own_receipts.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/storage/account_values.dart';
import '../../l10n/l10n.dart';
import '../chat/message_content.dart';

/// Most entries kept.
const kForYouKept = 30;

enum ForYouKind { reply, mention, reaction }

/// Something somebody did to you: replied, mentioned you or reacted.
@immutable
class ForYouEntry {
  const ForYouEntry({
    required this.eventId,
    required this.roomId,
    required this.senderId,
    required this.kind,
    required this.text,
    required this.time,
    this.reaction,
    this.target,
    this.thread,
  });

  factory ForYouEntry.fromJson(Map<String, Object?> json) => ForYouEntry(
    eventId: json['event'] as String,
    roomId: json['room'] as String,
    senderId: json['sender'] as String,
    kind: ForYouKind.values.byName(json['kind'] as String),
    text: json['text'] as String? ?? '',
    time: DateTime.fromMillisecondsSinceEpoch(json['ts'] as int),
    reaction: json['key'] as String?,
    target: json['target'] as String?,
    thread: json['thread'] as String?,
  );

  /// The reply, the mention or the reaction itself.
  final String eventId;
  final String roomId;
  final String senderId;
  final ForYouKind kind;

  /// The message for a reply or mention; your own message for a reaction.
  final String text;
  final DateTime time;

  /// The emoji of a reaction.
  final String? reaction;

  /// For a reaction, the message of yours it is on, whose text [text] holds:
  /// deleting that message has to take the text out of here as well.
  final String? target;

  /// The timeline it is in, see [threadIdOf]: reading the main one on another
  /// device does not read a thread. Null when an earlier version stored it.
  final String? thread;

  /// Where to jump: a reaction has no place of its own in the timeline.
  String get what => switch (kind) {
    ForYouKind.reply => l10n.replied,
    ForYouKind.mention => l10n.mentioned,
    ForYouKind.reaction =>
      l10n.reactedReactionMessage(reaction ?? '').replaceAll('  ', ' '),
  };

  Map<String, Object?> toJson() => {
    'event': eventId,
    'room': roomId,
    'sender': senderId,
    'kind': kind.name,
    'text': text,
    'ts': time.millisecondsSinceEpoch,
    'key': ?reaction,
    'target': ?target,
    'thread': ?thread,
  };

  @override
  bool operator ==(Object other) =>
      other is ForYouEntry && other.eventId == eventId;

  @override
  int get hashCode => eventId.hashCode;
}

@immutable
class ForYouState {
  const ForYouState({this.entries = const [], this.read = const {}});

  /// Newest first.
  final List<ForYouEntry> entries;
  final Set<String> read;

  int get unread => entries.where((e) => !read.contains(e.eventId)).length;

  bool isRead(ForYouEntry entry) => read.contains(entry.eventId);
}

/// The rooms whose newest messages are on screen right now, in a window that
/// has focus: each message list that is looking counts itself in.
///
/// A reaction moves nothing in the timeline a list could notice in time: it
/// is classified after the list has already marked its room read. So the log
/// asks here when it records an entry, and something that arrives while you
/// are watching its room never shows up as unread.
class RoomsInView {
  final _viewers = <String, Set<Object>>{};

  bool contains(String roomId) => _viewers[roomId]?.isNotEmpty ?? false;

  /// [viewer] is (or stops) looking at [roomId].
  void set(String roomId, Object viewer, {required bool looking}) {
    if (looking) {
      (_viewers[roomId] ??= {}).add(viewer);
    } else {
      _viewers[roomId]?.remove(viewer);
      if (_viewers[roomId]?.isEmpty ?? false) _viewers.remove(roomId);
    }
  }
}

final roomsInViewProvider = Provider<RoomsInView>((ref) => RoomsInView());

/// Decides whether [event] is for [me], and how.
///
/// [lookup] finds the event a reply or reaction points at; only its sender
/// matters.
Future<ForYouEntry?> classifyForYou(
  Event event,
  String me,
  Future<Event?> Function(String eventId) lookup,
) async {
  if (event.senderId == me) return null;
  if (event.relationshipType == RelationshipTypes.edit) return null;
  if (event.redacted) return null;

  ForYouEntry entry(
    ForYouKind kind,
    String text, {
    String? reaction,
    String? target,
    String? thread,
  }) => ForYouEntry(
    eventId: event.eventId,
    roomId: event.roomId ?? '',
    senderId: event.senderId,
    kind: kind,
    text: text,
    time: event.originServerTs,
    reaction: reaction,
    target: target,
    thread: thread,
  );

  if (event.type == EventTypes.Reaction) {
    final target = event.relationshipEventId;
    if (target == null) return null;
    final original = await lookup(target);
    if (original == null || original.senderId != me) return null;
    final key = event.content
        .tryGetMap<String, Object?>('m.relates_to')
        ?.tryGet<String>('key');
    return entry(
      ForYouKind.reaction,
      _plain(original.body),
      reaction: key,
      target: target,
      // A reaction is in the thread of the message it is on.
      thread: threadIdOf(original),
    );
  }

  if (event.type != EventTypes.Message) return null;
  final body = _plain(_withoutFallback(event.body));

  final thread = threadIdOf(event);
  final replyTo = event.inReplyToEventId();
  if (replyTo != null) {
    final original = await lookup(replyTo);
    if (original?.senderId == me) {
      return entry(ForYouKind.reply, body, thread: thread);
    }
  }

  final mentions = event.content.tryGetMap<String, Object?>('m.mentions');
  final ids = mentions?.tryGetList<String>('user_ids') ?? const [];
  if (ids.contains(me) || (mentions == null && event.body.contains(me))) {
    return entry(ForYouKind.mention, body, thread: thread);
  }
  return null;
}

/// A reply's body starts with the quoted original, which is not news.
String _withoutFallback(String body) {
  if (!body.startsWith('> ')) return body;
  final lines = body.split('\n');
  final start = lines.indexWhere((l) => !l.startsWith('> ') && l.isNotEmpty);
  return start < 0 ? body : lines.skip(start).join('\n');
}

String _plain(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Replies, mentions and reactions to you, as they arrive.
///
/// Kept in the account's own database, so Home still lists them after a
/// restart; what the homeserver's notification counts cannot say is who did
/// what. The entries hold message text, also from encrypted rooms, so they
/// live where the messages do: on-device encryption covers them and signing
/// out removes them.
class ForYouLog extends Notifier<ForYouState> {
  static const _key = 'home_for_you_v1';

  StreamSubscription<Event>? _subscription;
  late AccountValues _values;
  bool _loaded = false;
  Future<void> _writes = Future.value();
  Completer<void> _ready = Completer();

  /// Completes once what was stored has been read back.
  @visibleForTesting
  Future<void> get ready => _ready.future;

  @override
  ForYouState build() {
    final client = ref.watch(clientProvider);
    _values = ref.watch(accountValuesProvider);
    _loaded = false;
    _checked.clear();
    _ready = Completer();
    _subscription = client.onTimelineEvent.stream.listen(
      (event) => unawaited(_consider(client, event)),
    );
    // Read somewhere else (another device, another client) counts too: once
    // your own read receipt in a room is newer than an entry, it was seen.
    _syncSubscription = client.onSync.stream.listen(
      (_) => unawaited(_catchUpWithReceipts(client)),
    );
    ref.onDispose(() {
      _subscription?.cancel();
      _syncSubscription?.cancel();
    });
    unawaited(_load(client, _values));
    return const ForYouState();
  }

  StreamSubscription<SyncUpdate>? _syncSubscription;

  /// When events that receipts name were sent, and which thread older entries
  /// are in, as far as the local database could tell.
  final _sentAt = <String, DateTime>{};
  final _threads = <String, String>{};

  /// The receipts each unread entry was last checked against, to no avail.
  final _checked = <String, String>{};

  /// Whether [client] is still the account this list belongs to. The notifier
  /// is reused when the account changes, so ask after every wait.
  bool _isCurrent(Client client) =>
      ref.mounted && identical(client, ref.read(clientProvider));

  Future<void> _catchUpWithReceipts(Client client) async {
    final seen = <String>{};
    final orders = <String, List<String>>{};
    try {
      for (final entry in state.entries) {
        if (state.isRead(entry)) continue;
        final room = client.getRoomById(entry.roomId);
        if (room == null) continue;
        final read = await _readElsewhere(room, entry, orders);
        if (!_isCurrent(client)) return;
        if (read) seen.add(entry.eventId);
      }
    } catch (error) {
      debugPrint('for you: could not check the receipts: $error');
    }
    if (!_isCurrent(client)) return;
    // The list may have moved on while the database answered.
    final ids = {
      for (final e in state.entries)
        if (seen.contains(e.eventId) && !state.isRead(e)) e.eventId,
    };
    if (ids.isEmpty) return;
    _save(ForYouState(entries: state.entries, read: {...state.read, ...ids}));
  }

  /// [orders] holds the rooms' stored timelines for the length of one pass.
  Future<bool> _readElsewhere(
    Room room,
    ForYouEntry entry,
    Map<String, List<String>> orders,
  ) async {
    final thread = entry.thread ?? await _findThread(room, entry);
    final receipts = ownReceipts(room, thread);
    // Every sync asks, and hardly any brings a receipt.
    final now = [for (final r in receipts) '${r.eventId} ${r.ts}'].join(' ');
    if (receipts.isEmpty || _checked[entry.eventId] == now) return false;

    for (final receipt in receipts) {
      if (entry.kind == ForYouKind.reaction) {
        // Other clients put no receipt on a reaction, so for one it has to do
        // that its room was read after it came.
        if (receiptCovers(
          receipt,
          eventId: entry.eventId,
          time: entry.time,
          namedAt: null,
        )) {
          return true;
        }
        continue;
      }
      // The timeline's own order, newest first, as far as it is stored: the
      // times come from different servers, whose clocks may disagree.
      final order = orders[room.id] ??= await room.client.database
          .getEventIdList(room);
      final named = order.indexOf(receipt.eventId);
      final own = order.indexOf(entry.eventId);
      if (named >= 0 && own >= 0) {
        if (named <= own) return true;
        continue;
      }
      if (receiptCovers(
        receipt,
        eventId: entry.eventId,
        time: entry.time,
        namedAt: await _findSentAt(room, receipt.eventId),
      )) {
        return true;
      }
    }
    _checked[entry.eventId] = now;
    return false;
  }

  Future<DateTime?> _findSentAt(Room room, String eventId) async {
    if (_sentAt[eventId] case final known?) return known;
    final event = await room.client.database.getEventById(eventId, room);
    if (event == null) return null;
    return _sentAt[eventId] = event.originServerTs;
  }

  /// For an entry from a version that did not store its thread.
  Future<String?> _findThread(Room room, ForYouEntry entry) async {
    final id = entry.target ?? entry.eventId;
    if (_threads[id] case final known?) return known;
    final event = await room.client.database.getEventById(id, room);
    if (event == null) return null;
    return _threads[id] = threadIdOf(event);
  }

  /// Everything in [roomId] counts as seen: the room is open, scrolled to
  /// its newest message, in a window that has focus.
  void markRoomRead(String roomId) {
    final ids = {
      for (final e in state.entries)
        if (e.roomId == roomId && !state.isRead(e)) e.eventId,
    };
    if (ids.isEmpty) return;
    _save(ForYouState(entries: state.entries, read: {...state.read, ...ids}));
  }

  Future<void> _load(Client client, AccountValues values) async {
    var stored = const ForYouState();
    var changed = false;
    try {
      stored = _decode(await values.read(_key)) ?? stored;
      // Before 1.0 the list sat in the preference store, as plain text and
      // shared by every account. Take over what belongs to this account's
      // rooms, then remove it from there.
      final prefs = ref.read(prefsProvider);
      final legacy = _decode(prefs.getString(_key));
      if (prefs.containsKey(_key)) {
        await prefs.remove(_key);
        changed = true;
      }
      if (legacy != null) {
        stored = _merge(
          stored,
          ForYouState(
            entries: [
              for (final e in legacy.entries)
                if (client.getRoomById(e.roomId) != null) e,
            ],
            read: legacy.read,
          ),
        );
      }
    } catch (error) {
      debugPrint('for you: could not read the stored list: $error');
    }
    if (!ref.mounted || !identical(values, _values)) return;
    _loaded = true;
    final merged = _merge(stored, state);
    if (changed || merged.entries.length != stored.entries.length) {
      _save(merged);
    } else {
      state = merged;
    }
    await _catchUpWithReceipts(client);
    if (!_ready.isCompleted) _ready.complete();
  }

  static ForYouState _merge(ForYouState a, ForYouState b) {
    final byId = {
      for (final e in a.entries) e.eventId: e,
      for (final e in b.entries) e.eventId: e,
    };
    final entries = byId.values.toList()
      ..sort((x, y) => y.time.compareTo(x.time));
    final kept = entries.take(kForYouKept).toList();
    final ids = {for (final e in kept) e.eventId};
    return ForYouState(
      entries: kept,
      read: {...a.read, ...b.read}..retainWhere(ids.contains),
    );
  }

  static ForYouState? _decode(String? raw) {
    if (raw == null) return null;
    try {
      final json = (jsonDecode(raw) as Map).cast<String, Object?>();
      return ForYouState(
        entries: [
          for (final e in json['entries'] as List? ?? const [])
            ForYouEntry.fromJson((e as Map).cast<String, Object?>()),
        ],
        read: {...(json['read'] as List? ?? const []).cast<String>()},
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  void _save(ForYouState next) {
    state = next;
    // What arrives before the stored list is read is merged into it then.
    if (!_loaded) return;
    final values = _values;
    final raw = jsonEncode({
      'entries': [for (final e in next.entries) e.toJson()],
      'read': next.read.toList(),
    });
    _writes = _writes
        .then((_) => values.write(_key, raw))
        .catchError(
          (Object error) => debugPrint('for you: could not save: $error'),
        );
  }

  Future<void> _consider(Client client, Event event) async {
    final me = client.userID;
    final room = event.room;
    if (me == null) return;
    if (event.type == EventTypes.Redaction) {
      if (event.redacts case final gone?) forget(gone);
      return;
    }
    try {
      final found = await classifyForYou(event, me, room.getEventById);
      // The lookup can outlast a switch to another account, whose list this
      // must not end up in.
      if (found == null || !_isCurrent(client)) return;
      record(found);
      // A receipt for it may have come with the same sync, which is over.
      await _catchUpWithReceipts(client);
    } catch (error) {
      debugPrint('for you: ${event.eventId}: $error');
    }
  }

  /// Adds [entry] unless it is already there. Read at once if its room is
  /// on screen.
  @visibleForTesting
  void record(ForYouEntry entry) {
    if (state.entries.contains(entry)) return;
    final entries = [entry, ...state.entries]
      ..sort((a, b) => b.time.compareTo(a.time));
    final kept = entries.take(kForYouKept).toList();
    final ids = {for (final e in kept) e.eventId};
    final seen = ref.read(roomsInViewProvider).contains(entry.roomId);
    _save(
      ForYouState(
        entries: kept,
        read: {...state.read.where(ids.contains), if (seen) entry.eventId}
          ..retainWhere(ids.contains),
      ),
    );
  }

  /// Drops what was deleted: the reply or mention itself, a reaction that
  /// was taken back, or a reaction on a message of yours you deleted (whose
  /// text the entry holds).
  @visibleForTesting
  void forget(String eventId) {
    final kept = [
      for (final e in state.entries)
        if (e.eventId != eventId && e.target != eventId) e,
    ];
    if (kept.length == state.entries.length) return;
    final ids = {for (final e in kept) e.eventId};
    _save(
      ForYouState(entries: kept, read: state.read.where(ids.contains).toSet()),
    );
  }

  void markRead(ForYouEntry entry) => _save(
    ForYouState(entries: state.entries, read: {...state.read, entry.eventId}),
  );

  /// Marks read what came from [roomIds] only: "Mark all read" on a
  /// space's overview.
  void markAllReadIn(Set<String> roomIds) => _save(
    ForYouState(
      entries: state.entries,
      read: {
        ...state.read,
        for (final e in state.entries)
          if (roomIds.contains(e.roomId)) e.eventId,
      },
    ),
  );

  void markAllRead() => _save(
    ForYouState(
      entries: state.entries,
      read: {for (final e in state.entries) e.eventId},
    ),
  );
}

final forYouProvider = NotifierProvider<ForYouLog, ForYouState>(ForYouLog.new);

/// Answers [entry] from Home, without opening its room: "Reply directly" in
/// For you. A reply to the message, in its thread when it is in one, and naming
/// its sender so their client notifies them, as the composer does. False when
/// the message cannot be found any more.
Future<bool> replyFromHome(
  Client client,
  ForYouEntry entry,
  String text,
) async {
  final body = text.trim();
  if (body.isEmpty) return false;
  final room = client.getRoomById(entry.roomId);
  if (room == null) return false;
  try {
    final event = await room.getEventById(entry.eventId);
    if (event == null) return false;
    final thread = event.relationshipType == RelationshipTypes.thread
        ? event.relationshipEventId
        : null;
    // The SDK answers null rather than throwing for most server refusals and
    // for a send that ran out of retries: that is a failure too.
    final sentId = await room.sendEvent(
      textMessageContent(
        body,
        alsoMention: {if (event.senderId != client.userID) event.senderId},
      ),
      inReplyTo: event,
      threadRootEventId: thread,
    );
    return sentId != null;
  } catch (error) {
    debugPrint('Could not reply from Home in ${entry.roomId}: $error');
    return false;
  }
}
