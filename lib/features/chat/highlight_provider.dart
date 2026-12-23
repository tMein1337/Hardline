// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a jump is after.
enum JumpTarget {
  /// The message itself. One in a thread opens the thread.
  message,

  /// Where the message is in the room, or the message before that: where
  /// reading stopped.
  lastRead,

  /// Where the message is in the room, or the message after that: where a
  /// day begins.
  dayStart,
}

/// "Take me to this message, and mark it when you get there."
///
/// The [seq] is what makes asking twice work. Without it a second request for
/// the same event compares equal to the first, `ref.listen` sees no change and
/// nothing happens — which is precisely what someone does when the first jump
/// scrolled somewhere they did not expect and they click the row again.
@immutable
class HighlightRequest {
  HighlightRequest({
    required this.roomId,
    required this.eventId,
    required this.seq,
    this.target = JumpTarget.message,
    this.answer = false,
  }) : _at = DateTime.now();

  final DateTime _at;

  /// Whether the list came long after the jump, for instance because a call
  /// covered the chat. It still scrolls there, but nobody expects to answer.
  bool get stale => DateTime.now().difference(_at) > const Duration(seconds: 5);

  final String roomId;
  final String eventId;
  final int seq;
  final JumpTarget target;

  /// Whether the composer gets ready to answer the message on arrival.
  final bool answer;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HighlightRequest &&
          roomId == other.roomId &&
          eventId == other.eventId &&
          seq == other.seq &&
          target == other.target &&
          answer == other.answer;

  @override
  int get hashCode => Object.hash(roomId, eventId, seq, target, answer);
}

/// The pending jump, if any.
///
/// Deliberately a request rather than a piece of scroll state: the message list
/// is rebuilt from scratch when the room changes (it is keyed by room id), so
/// the target has to survive somewhere the list does not. `MessageList` listens
/// here and clears the request once it has acted on it.
class HighlightedEvent extends Notifier<HighlightRequest?> {
  int _seq = 0;

  /// How many jumps there have been, to tell whether one came in between.
  int get count => _seq;

  /// Where the last jump went, also after it has arrived.
  String? get lastEventId => _lastEventId;
  String? _lastEventId;

  @override
  HighlightRequest? build() => null;

  void request({
    required String roomId,
    required String eventId,
    JumpTarget target = JumpTarget.message,
    bool answer = false,
  }) {
    _lastEventId = eventId;
    state = HighlightRequest(
      roomId: roomId,
      eventId: eventId,
      seq: ++_seq,
      target: target,
      answer: answer,
    );
  }

  void clear() => state = null;
}

final highlightedEventProvider =
    NotifierProvider<HighlightedEvent, HighlightRequest?>(HighlightedEvent.new);
