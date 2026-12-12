// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A poll being written in the composer card.
@immutable
class PollDraft {
  const PollDraft({
    this.question = '',
    this.options = const ['', ''],
    this.disclosed = false,
  });

  final String question;
  final List<String> options;

  /// Whether everyone sees the results while the poll runs. Off means
  /// "results after voting", which is MSC3381's undisclosed kind: results show
  /// once the poll has ended.
  final bool disclosed;

  /// The most answers MSC3381 allows.
  static const maxOptions = 20;

  List<String> get filledOptions => [
    for (final option in options)
      if (option.trim().isNotEmpty) option.trim(),
  ];

  /// Ready to send: a question and at least two answers.
  bool get isComplete =>
      question.trim().isNotEmpty && filledOptions.length >= 2;

  PollDraft copyWith({
    String? question,
    List<String>? options,
    bool? disclosed,
  }) => PollDraft(
    question: question ?? this.question,
    options: options ?? this.options,
    disclosed: disclosed ?? this.disclosed,
  );
}

/// Poll drafts by room. Kept outside the composer for the same reason as the
/// staged attachments: the composer is taken down when a call takes the column.
class PollDrafts extends Notifier<Map<String, PollDraft>> {
  @override
  Map<String, PollDraft> build() => const {};

  void start(String roomId) {
    if (state.containsKey(roomId)) return;
    state = {...state, roomId: const PollDraft()};
  }

  void set(String roomId, PollDraft draft) => state = {...state, roomId: draft};

  void clear(String roomId) {
    if (!state.containsKey(roomId)) return;
    state = {...state}..remove(roomId);
  }
}

final pollDraftsProvider = NotifierProvider<PollDrafts, Map<String, PollDraft>>(
  PollDrafts.new,
);

final roomPollDraftProvider = Provider.family<PollDraft?, String>(
  (ref, roomId) => ref.watch(pollDraftsProvider)[roomId],
);
