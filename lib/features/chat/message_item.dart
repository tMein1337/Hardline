// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

import 'reactions.dart';
import 'threads/thread_summary.dart';
import 'verification_request.dart';

/// One row in the message list.
///
/// These hold live `Event` objects, which the SDK mutates. That is safe here
/// only because they live inside a `ChangeNotifier` rather than provider state
/// — see `timeline_controller.dart` for why the timeline is the one place the
/// snapshot approach is deliberately not used.
sealed class TimelineItem {
  const TimelineItem();

  /// Stable identity for list keys.
  String get key;
}

/// A chat message.
class MessageItem extends TimelineItem {
  const MessageItem({
    required this.event,
    required this.showHeader,
    Event? original,
    this.reactions = const [],
    this.thread,
    this.verificationEnd,
  }) : original = original ?? event;

  /// For a verification request: how it ended, from the events that refer to
  /// it. Null for every other message, and while it is still going.
  final VerificationEnd? verificationEnd;

  /// The thread started from this message, drawn under it as a link into
  /// the thread. Null when nobody has answered in a thread.
  final ThreadSummary? thread;

  /// The reactions on this message, one entry per key.
  final List<ReactionSummary> reactions;

  /// What to draw: the newest edit's content when there is one.
  final Event event;

  /// The event as first sent.
  ///
  /// Differs from [event] only for an edited message, and matters because
  /// everything that *points at* a message — a reply, a reaction, a further
  /// edit — points at the original's id. The display copy carries the edit's
  /// id and the edit's content, which has no reply relation in it.
  final Event original;

  /// Whether what is drawn is an edit rather than the message as sent.
  bool get edited => !identical(event, original);

  /// False for a continuation line — a message from the same sender close in
  /// time to the one before it, drawn without a repeated avatar and name.
  final bool showHeader;

  @override
  String get key => original.eventId;
}

/// A membership change, topic edit and similar — rendered as a muted one-liner.
class SystemItem extends TimelineItem {
  const SystemItem({required this.event, this.declinedBy = const []});

  final Event event;

  /// For a call ring: who said they are not coming, oldest first. Empty for
  /// everything else.
  final List<String> declinedBy;

  @override
  String get key => event.eventId;
}

/// The dated rule between two calendar days.
class DateSeparatorItem extends TimelineItem {
  const DateSeparatorItem(this.date);

  final DateTime date;

  @override
  String get key => 'date-${date.year}-${date.month}-${date.day}';
}
