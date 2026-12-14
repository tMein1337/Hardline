// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// Whether [event] is a message inside a thread (an `m.thread` relation).
///
/// Such messages are drawn in the thread, not in the room's own list. The
/// root of a thread is an ordinary message and is not one of these.
bool isThreadReply(Event event) =>
    event.relationshipType == RelationshipTypes.thread;

/// The thread [event] belongs to, or null if it is not in one.
String? threadRootIdOf(Event event) =>
    isThreadReply(event) ? event.relationshipEventId : null;

/// What the room's list shows under the root of a thread.
@immutable
class ThreadSummary {
  const ThreadSummary({
    required this.count,
    this.latest,
    this.participated = false,
  });

  /// How many messages the thread has, the root not counted.
  final int count;

  /// The newest of them, when known.
  final Event? latest;

  /// Whether we wrote in the thread ourselves.
  final bool participated;

  @override
  bool operator ==(Object other) =>
      other is ThreadSummary &&
      count == other.count &&
      latest?.eventId == other.latest?.eventId &&
      participated == other.participated;

  @override
  int get hashCode => Object.hash(count, latest?.eventId, participated);
}

/// The thread under [root], or null if nobody has answered in one.
///
/// Two sources, because neither is complete on its own. The server bundles a
/// count and the newest reply onto the root (`unsigned.m.relations.m.thread`),
/// but only as of when the root was delivered. The [timeline] knows the replies
/// it has seen since, or all of them once the thread was opened.
ThreadSummary? threadSummaryOf(Event root, Timeline? timeline) {
  final bundled = bundledThreadOf(root);
  final local = timeline == null
      ? const <Event>[]
      : threadRepliesIn(timeline, root.eventId);
  if (bundled == null && local.isEmpty) return null;

  final me = root.room.client.userID;
  final newestLocal = local.isEmpty ? null : local.last;

  var count = local.length;
  Event? latest = newestLocal;
  var participated = local.any((event) => event.senderId == me);

  if (bundled != null) {
    // Replies seen since the server summed up the thread are on top of its
    // count. Before that, the server's count stands: what is loaded locally
    // may be only the newest few.
    final since = bundled.latest == null
        ? local.length
        : local
              .where(
                (event) =>
                    event.eventId != bundled.latest!.eventId &&
                    event.originServerTs.isAfter(
                      bundled.latest!.originServerTs,
                    ),
              )
              .length;
    final total = bundled.count + since;
    if (total > count) count = total;
    participated = participated || bundled.participated;
    if (latest == null ||
        (bundled.latest != null &&
            bundled.latest!.originServerTs.isAfter(latest.originServerTs))) {
      latest = bundled.latest ?? latest;
    }
  }
  if (count == 0) return null;
  return ThreadSummary(
    count: count,
    latest: latest,
    participated: participated,
  );
}

/// The summary the server bundled onto [root], if any.
ThreadSummary? bundledThreadOf(Event root) {
  final relations = root.unsigned?['m.relations'];
  if (relations is! Map) return null;
  final thread = relations[RelationshipTypes.thread];
  if (thread is! Map) return null;
  final count = thread['count'];
  final latestJson = thread['latest_event'];
  Event? latest;
  if (latestJson is Map) {
    try {
      latest = Event.fromJson(Map<String, Object?>.from(latestJson), root.room);
    } catch (_) {
      latest = null;
    }
  }
  return ThreadSummary(
    count: count is int ? count : 0,
    latest: latest,
    participated: thread['current_user_participated'] == true,
  );
}

/// The replies in the thread under [rootId] that [timeline] knows, oldest
/// first. Redacted ones are left out.
List<Event> threadRepliesIn(Timeline timeline, String rootId) {
  final seen = <String>{};
  final replies = <Event>[];
  final aggregated =
      timeline.aggregatedEvents[rootId]?[RelationshipTypes.thread] ??
      const <Event>{};
  for (final event in aggregated) {
    if (event.redacted || !isThreadReply(event)) continue;
    if (seen.add(event.eventId)) replies.add(event);
  }
  replies.sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
  return replies;
}
