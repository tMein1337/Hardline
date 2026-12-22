// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../voice/matrix_rtc_membership.dart';
import '../voice/ring_declines.dart';
import 'message_deletion.dart';
import 'chat_prefs.dart';
import 'message_item.dart';
import 'reactions.dart';
import 'threads/thread_summary.dart';
import 'verification_request.dart';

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
  // Live location (MSC3672): a row when somebody starts or stops sharing.
  kBeaconInfoType,
  kBeaconInfoStableType,
};

const kBeaconInfoType = 'org.matrix.msc3672.beacon_info';
const kBeaconInfoStableType = 'm.beacon_info';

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
/// [display] decides which of the optional rows are drawn (Settings › Chat ›
/// Timeline). [showDeleted] keeps a deleted message as a row that says so
/// (see `MessageBody`); off, it leaves no trace, as it did before deleting
/// was possible here.
List<TimelineItem> buildTimelineItems(
  Timeline timeline, {
  TimelineDisplay display = kDefaultTimelineDisplay,
  bool showDeleted = true,
}) {
  // Resolve edits and drop rows that are not rendered, so that "the previous
  // message" means the previous *visible* message.
  final originals = <Event>[
    for (final event in timeline.events)
      if (_isRenderable(event, display, showDeleted: showDeleted)) event,
  ];
  final visible = <Event>[
    for (final event in originals) event.getDisplayEvent(timeline),
  ];

  // By when the messages were sent, not by when they were edited.
  final flags = computeGroupingFlags([
    for (final event in originals)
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
              verification: isVerificationRequest(original)
                  ? verificationRecordOf(original, timeline)
                  : null,
              // A reply always gets its own header: the quote above it is
              // about this message alone, and drawn on a continuation line
              // it would look like it belonged to the message before.
              showHeader:
                  flags[i].startsGroup ||
                  original.inReplyToEventId(includingFallback: false) != null,
            )
          : _systemItem(event, timeline),
    );

    // Appended after, so it renders above this message in the reversed list.
    if (flags[i].crossesDay) {
      items.add(DateSeparatorItem(original.originServerTs));
    }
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
  TimelineDisplay display = kDefaultTimelineDisplay,
  bool showDeleted = true,
}) {
  final originals = <Event>[
    root,
    for (final event in threadRepliesIn(timeline, root.eventId))
      if (_isRenderable(
        event,
        display,
        showDeleted: showDeleted,
        inThread: true,
      ))
        event,
  ].reversed.toList();
  final visible = <Event>[
    for (final event in originals) event.getDisplayEvent(timeline),
  ];

  // By when the messages were sent, not by when they were edited.
  final flags = computeGroupingFlags([
    for (final event in originals)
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
          : _systemItem(event, timeline),
    );
    if (flags[i].crossesDay) {
      items.add(DateSeparatorItem(original.originServerTs));
    }
  }
  return items;
}

/// A system row, with the declines a call ring collected.
SystemItem _systemItem(Event event, Timeline timeline) => SystemItem(
  event: event,
  declinedBy: kRtcRingEventTypes.contains(event.type)
      ? declinersOf(event, timeline)
      : const [],
);

bool _isRenderable(
  Event event,
  TimelineDisplay display, {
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
    return (showDeleted &&
            isMessageType(event.type) &&
            !isDeletedEdit(event.redactedBecause?.content)) ||
        display.showHiddenEvents;
  }

  if (event.type == EventTypes.RoomMember) {
    switch (memberChangeOf(
      event.content,
      event.prevContent,
      bySelf: event.senderId == event.stateKey,
    )) {
      case MemberChange.joinLeave when !display.showJoinLeave:
      case MemberChange.profile when !display.showProfileChanges:
        return false;
      case _:
        return true;
    }
  }

  return isRenderableType(event.type) || display.showHiddenEvents;
}

/// What a member event changed, as far as the timeline filters care.
enum MemberChange { joinLeave, profile, other }

/// Sorts a member event into [MemberChange] from its content and the content
/// it replaced. Plain maps so it can be tested without a `Room`.
@visibleForTesting
MemberChange memberChangeOf(
  Map<String, Object?> content,
  Map<String, Object?>? prev, {
  bool bySelf = true,
}) {
  final now = content['membership'];
  final before = prev?['membership'];
  if (now == 'join' && before == 'join') {
    return content['displayname'] != prev?['displayname'] ||
            content['avatar_url'] != prev?['avatar_url']
        ? MemberChange.profile
        : MemberChange.other;
  }
  if (now == 'join') return MemberChange.joinLeave;
  // Leaving on one's own. A leave sent by somebody else is a kick, and a
  // leave after an invite is a rejection or a withdrawn invite: both stay.
  if (now == 'leave' && before == 'join' && bySelf) {
    return MemberChange.joinLeave;
  }
  return MemberChange.other;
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
///
/// An event still typed `m.room.encrypted` is one the SDK could not decrypt
/// (it replaces the event once a key turns up). It gets a row saying so, as
/// in Element: leaving it out made the message vanish without a trace, and a
/// history made only of such events looked like a chat that never finished
/// loading.
bool isRenderableType(String type) =>
    isMessageType(type) ||
    _systemEventTypes.contains(type) ||
    kRtcRingEventTypes.contains(type) ||
    type == EventTypes.Encrypted;

/// Events drawn as messages: with a sender line, grouping with the sender's
/// other messages, open to replies and reactions. Text and files, stickers,
/// and polls.
bool isMessageType(String type) =>
    type == EventTypes.Message ||
    type == EventTypes.Sticker ||
    type == PollEventContent.startType;

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
