// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../voice/matrix_rtc_membership.dart';
import 'message_deletion.dart';
import 'message_item.dart';
import 'reactions.dart';
import 'threads/thread_summary.dart';

/// How far apart two messages from the same sender may be and still be drawn as
/// one block.
const kGroupWindow = Duration(minutes: 7);

/// State events worth showing inline. Everything else is noise for a chat view.
const _systemEventTypes = {
  EventTypes.RoomMember,
  EventTypes.RoomName,
  EventTypes.RoomTopic,
  EventTypes.RoomCreate,
  EventTypes.Encryption,
  EventTypes.RoomAvatar,
  EventTypes.RoomTombstone,
};

/// The only facts the grouping rule needs about an event.
typedef GroupingEvent = ({String senderId, String type, DateTime timestamp});

/// What the renderer needs to know about one row.
typedef GroupingFlags = ({bool startsGroup, bool crossesDay});

/// Decides which rows start a new visual block and which cross a day boundary.
///
/// Split out from [buildTimelineItems] so the rule can be tested with plain
/// records — building a real `Timeline` would require a `Room`, a `Client` and
/// a database.
///
/// **Ordering contract:** [events] is newest-first, matching
/// `Timeline.events`, and the result is index-aligned with it. So `index + 1`
/// is the *older* neighbour. Getting this backwards yields a chronologically
/// inverted chat that looks plausible until you scroll, which is why
/// `message_grouping_test.dart` asserts the direction explicitly.
@visibleForTesting
List<GroupingFlags> computeGroupingFlags(List<GroupingEvent> events) {
  return [
    for (var i = 0; i < events.length; i++)
      _flagsFor(events[i], older: i + 1 < events.length ? events[i + 1] : null),
  ];
}

GroupingFlags _flagsFor(GroupingEvent event, {required GroupingEvent? older}) {
  // The oldest loaded event always starts a block and gets a date rule above it.
  if (older == null) return (startsGroup: true, crossesDay: true);

  final crossesDay = !_isSameDay(event.timestamp, older.timestamp);

  final startsGroup =
      crossesDay ||
      older.senderId != event.senderId ||
      !isMessageType(older.type) ||
      !isMessageType(event.type) ||
      event.timestamp.difference(older.timestamp).abs() > kGroupWindow;

  return (startsGroup: startsGroup, crossesDay: crossesDay);
}

/// Turns a timeline into display rows.
///
/// [showDeleted] keeps a deleted message as a row that says so (see
/// `MessageBody`); off, it leaves no trace, as it did before deleting was
/// possible here.
List<TimelineItem> buildTimelineItems(
  Timeline timeline, {
  bool showDeleted = true,
}) {
  // Resolve edits and drop rows that are not rendered, so that "the previous
  // message" means the previous *visible* message.
  final originals = <Event>[
    for (final event in timeline.events)
      if (_isRenderable(event, showDeleted: showDeleted)) event,
  ];
  final visible = <Event>[
    for (final event in originals) event.getDisplayEvent(timeline),
  ];

  final flags = computeGroupingFlags([
    for (final event in visible)
      (
        senderId: event.senderId,
        type: event.type,
        timestamp: event.originServerTs,
      ),
  ]);

  final items = <TimelineItem>[];
  for (var i = 0; i < visible.length; i++) {
    final event = visible[i];
    final original = originals[i];

    items.add(
      isMessageType(event.type)
          ? MessageItem(
              event: event,
              original: original,
              reactions: original.redacted
                  ? const []
                  : reactionsOf(original, timeline),
              thread: threadSummaryOf(original, timeline),
              // A reply always gets its own header: the quote above it is
              // about this message alone, and drawn on a continuation line
              // it would look like it belonged to the message before.
              showHeader:
                  flags[i].startsGroup ||
                  original.inReplyToEventId(includingFallback: false) != null,
            )
          : SystemItem(event: event),
    );

    // Appended after, so it renders above this message in the reversed list.
    if (flags[i].crossesDay) items.add(DateSeparatorItem(event.originServerTs));
  }

  return items;
}

/// Turns the thread under [root] into display rows, newest first like
/// [buildTimelineItems], with the root itself as the oldest row.
///
/// The thread's messages come from the timeline's aggregation, which holds
/// what arrived live and what `TimelineController.loadThread` fetched.
List<TimelineItem> buildThreadItems(
  Timeline timeline,
  Event root, {
  bool showDeleted = true,
}) {
  final originals = <Event>[
    root,
    for (final event in threadRepliesIn(timeline, root.eventId))
      if (_isRenderable(event, showDeleted: showDeleted, inThread: true)) event,
  ].reversed.toList();
  final visible = <Event>[
    for (final event in originals) event.getDisplayEvent(timeline),
  ];

  final flags = computeGroupingFlags([
    for (final event in visible)
      (
        senderId: event.senderId,
        type: event.type,
        timestamp: event.originServerTs,
      ),
  ]);

  final items = <TimelineItem>[];
  for (var i = 0; i < visible.length; i++) {
    final event = visible[i];
    final original = originals[i];
    final isRoot = identical(original, root);
    items.add(
      isMessageType(event.type)
          ? MessageItem(
              event: event,
              original: original,
              reactions: original.redacted
                  ? const []
                  : reactionsOf(original, timeline),
              // The root always gets its header: it is what the thread is
              // about, and the first reply must not read as part of it.
              showHeader:
                  isRoot ||
                  (i + 1 < originals.length &&
                      identical(originals[i + 1], root)) ||
                  flags[i].startsGroup ||
                  original.inReplyToEventId(includingFallback: false) != null,
            )
          : SystemItem(event: event),
    );
    if (flags[i].crossesDay) items.add(DateSeparatorItem(event.originServerTs));
  }
  return items;
}

bool _isRenderable(
  Event event, {
  required bool showDeleted,
  bool inThread = false,
}) {
  // Messages in a thread are drawn in the thread, not in the room's list.
  if (!inThread && isThreadReply(event)) return false;
  // Edits and reactions are folded into the event they target.
  final relation = event.relationshipType;
  if (relation == RelationshipTypes.edit ||
      relation == RelationshipTypes.reaction) {
    return false;
  }
  if (event.redacted) {
    return showDeleted &&
        isMessageType(event.type) &&
        !isDeletedEdit(event.redactedBecause?.content);
  }

  return isRenderableType(event.type);
}

/// Whether an event of this type gets a row at all.
///
/// Split from [_isRenderable] so it can be tested without a `Room`, a `Client`
/// and a database, the same reason [computeGroupingFlags] takes plain records.
///
/// The MatrixRTC ring is here for a specific reason. It carries
/// `m.mentions: {room: true}`, so the homeserver gives it a highlight and the
/// room gets an unread badge — while this list, which admitted only messages
/// and state, drew nothing. The result was a red 1 over an apparently empty
/// conversation, with no way to find out what caused it. An event that can
/// badge a room has to be visible in it.
///
/// The call **membership** is deliberately still excluded. It is state, it
/// changes on every join, leave and two-minute heartbeat, and rendering it
/// would bury the conversation under call bookkeeping — the room list already
/// shows who is in a call.
bool isRenderableType(String type) =>
    isMessageType(type) ||
    _systemEventTypes.contains(type) ||
    kRtcRingEventTypes.contains(type);

/// Events drawn as messages: with a sender line, grouping with the sender's
/// other messages, open to replies and reactions. Text and files, stickers,
/// and polls.
bool isMessageType(String type) =>
    type == EventTypes.Message ||
    type == EventTypes.Sticker ||
    type == PollEventContent.startType;

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
