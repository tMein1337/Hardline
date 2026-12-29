// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../people/starting_chats.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../timeline_provider.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// Whether [event] is an MSC3381 poll that this client draws as one.
bool isPollStart(Event event) => event.type == PollEventContent.startType;

/// The question of a poll, or null if the event is not a readable poll.
String? pollQuestion(Event event) {
  if (!isPollStart(event)) return null;
  try {
    return event.parsedPollEventContent.pollStartContent.question.mText;
  } catch (_) {
    return null;
  }
}

/// What a poll shows of its votes: the counts, who has voted, and whether
/// the results may be shown yet.
@immutable
class PollTally {
  const PollTally({
    required this.counts,
    required this.voters,
    required this.mine,
    required this.ended,
    required this.disclosed,
  });

  /// Votes per answer id.
  final Map<String, int> counts;
  final int voters;

  /// The answer ids we chose, empty if we have not voted.
  final Set<String> mine;
  final bool ended;
  final bool disclosed;

  /// Results show while a disclosed poll runs, and for every poll once it
  /// has ended.
  bool get showResults => disclosed || ended;

  /// Counts the newest vote of each person, ignoring answers the poll does
  /// not have and votes over [maxSelections].
  factory PollTally.from({
    required Map<String, Set<String>> responses,
    required Iterable<String> answerIds,
    required int maxSelections,
    required String? me,
    required bool ended,
    required bool disclosed,
  }) {
    final known = answerIds.toSet();
    final counts = {for (final id in known) id: 0};
    var voters = 0;
    var mine = <String>{};
    for (final MapEntry(key: user, value: chosen) in responses.entries) {
      final valid = chosen.where(known.contains).toSet();
      if (valid.isEmpty || valid.length > maxSelections) continue;
      voters++;
      for (final id in valid) {
        counts[id] = counts[id]! + 1;
      }
      if (user == me) mine = valid;
    }
    return PollTally(
      counts: counts,
      voters: voters,
      mine: mine,
      ended: ended,
      disclosed: disclosed,
    );
  }
}

/// A poll in the timeline: the question, one row per answer to vote with, and
/// the results when the poll allows them to be seen.
class PollView extends ConsumerWidget {
  const PollView({super.key, required this.event});

  final Event event;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PollStartContent poll;
    try {
      poll = event.parsedPollEventContent.pollStartContent;
    } catch (_) {
      return Text(
        l10n.pollCouldNotRead,
        style: context.text.messageBody.copyWith(
          color: context.colors.textMuted,
        ),
      );
    }
    final controller = ref.watch(timelineControllerProvider(event.roomId!));

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final timeline = controller.timelineOf(event.eventId);
        final tally = PollTally.from(
          responses: timeline == null
              ? const {}
              : event.getPollResponses(timeline),
          answerIds: poll.answers.map((answer) => answer.id),
          maxSelections: poll.maxSelections,
          me: event.room.client.userID,
          ended: timeline != null && event.getPollHasBeenEnded(timeline),
          disclosed: poll.kind == PollKind.disclosed,
        );
        return _PollCard(event: event, poll: poll, tally: tally);
      },
    );
  }
}

class _PollCard extends StatelessWidget {
  const _PollCard({
    required this.event,
    required this.poll,
    required this.tally,
  });

  final Event event;
  final PollStartContent poll;
  final PollTally tally;

  bool get _canEnd =>
      !tally.ended &&
      event.status.isSent &&
      (event.senderId == event.room.client.userID || event.room.canRedact);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final small = context.text.timestamp;
    final votes = tally.voters == 1 ? '1 vote' : '${tally.voters} votes';
    final status = tally.ended
        ? l10n.finalResultsVotes(votes)
        : tally.showResults
        ? votes
        : l10n.votesResultsAfterPoll(votes);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Container(
        key: Key('poll_${event.eventId}'),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        decoration: ShapeDecoration(
          shape: shapes.rounded(
            shapes.rowRadius + 4,
            BorderSide(color: colors.divider),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Row(
              children: [
                Icon(Icons.bar_chart_rounded, size: 16, color: colors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: EmojiText(
                    poll.question.mText,
                    style: context.text.messageBody.copyWith(
                      color: colors.textHeader,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            for (final answer in poll.answers)
              _AnswerRow(
                key: Key('poll_answer_${answer.id}'),
                text: answer.mText,
                count: tally.counts[answer.id] ?? 0,
                total: tally.voters,
                chosen: tally.mine.contains(answer.id),
                showResults: tally.showResults,
                onTap: tally.ended || !event.status.isSent
                    ? null
                    : () => unawaited(_vote(context, answer.id)),
              ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    status,
                    style: small.copyWith(color: colors.textMuted),
                  ),
                ),
                if (_canEnd)
                  Hoverable(
                    key: Key('poll_end_${event.eventId}'),
                    onTap: () => unawaited(_end(context)),
                    builder: (context, hovered) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: ShapeDecoration(
                        color: hovered ? colors.listItemHover : null,
                        shape: shapes.rounded(6),
                      ),
                      child: Text(
                        l10n.endPoll,
                        style: small.copyWith(
                          color: hovered ? colors.textHeader : colors.textMuted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _vote(BuildContext context, String answerId) async {
    if (tally.mine.length == 1 && tally.mine.contains(answerId)) return;
    if (isHeldBack(context, event.room.id)) return;
    try {
      await event.answerPoll([answerId]);
    } catch (error) {
      debugPrint('Could not vote in ${event.eventId}: $error');
    }
  }

  Future<void> _end(BuildContext context) async {
    if (isHeldBack(context, event.room.id)) return;
    try {
      await event.endPoll();
    } catch (error) {
      debugPrint('Could not end ${event.eventId}: $error');
    }
  }
}

class _AnswerRow extends StatelessWidget {
  const _AnswerRow({
    super.key,
    required this.text,
    required this.count,
    required this.total,
    required this.chosen,
    required this.showResults,
    required this.onTap,
  });

  final String text;
  final int count;
  final int total;
  final bool chosen;
  final bool showResults;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shape = context.shapes.rounded(
      8,
      BorderSide(color: chosen ? colors.accent : colors.divider),
    );
    final share = showResults && total > 0 ? count / total : 0.0;

    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: Container(
          height: 32,
          decoration: ShapeDecoration(
            color: hovered && onTap != null ? colors.listItemHover : null,
            shape: shape,
          ),
          child: Stack(
            children: [
              // The share of the votes, as a bar behind the answer.
              if (share > 0)
                FractionallySizedBox(
                  widthFactor: share,
                  heightFactor: 1,
                  child: ColoredBox(
                    color: colors.accent.withValues(alpha: 0.22),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Icon(
                      chosen
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 14,
                      color: chosen ? colors.accent : colors.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: EmojiText(
                        text,
                        style: context.text.messageBody,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (showResults)
                      Text(
                        '$count',
                        style: context.text.timestamp.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
