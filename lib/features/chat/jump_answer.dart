// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Answering a message that was jumped to: what the message list and the
/// composer under it tell each other once the list is there.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import 'attachments/attachment_draft_controller.dart';
import 'composer_target.dart';
import 'message_drafts.dart';
import 'polls/poll_draft.dart';

/// Links a message list to the composer of the same chat.
class JumpAnswerLink {
  JumpAnswerHandler? _composer;

  void attach(JumpAnswerHandler composer) => _composer = composer;

  /// Only if [composer] is still the attached one: a room change builds the
  /// new composer before it disposes of the old.
  void detach(JumpAnswerHandler composer) {
    if (identical(_composer, composer)) _composer = null;
  }

  /// See [JumpAnswerHandler.touches].
  int? get touches => _composer?.touches;

  /// Whether the caret is in the composer.
  bool get focused => _composer?.focused ?? false;

  void answer(Event? event) => _composer?.answer(event);
}

abstract interface class JumpAnswerHandler {
  /// Counts what is typed and sent, to tell whether anything was since.
  int get touches;

  bool get focused;

  /// Takes the caret, and answers [event] if [mayAnswer] allows it.
  void answer(Event? event);
}

/// Whether the composer [scope] may be pointed at [event] without being
/// asked to: nothing unsent there must end up as an answer to it.
bool mayAnswer(WidgetRef ref, String scope, Event event) =>
    event.status.isSent &&
    !event.redacted &&
    ref.read(composerTargetsProvider)[scope] is! EditTarget &&
    ref.read(roomDraftProvider(scope)).trim().isEmpty &&
    ref.read(roomAttachmentsProvider(scope)).isEmpty &&
    ref.read(roomPollDraftProvider(scope)) == null;

/// The text field that had the focus at some point, and what was in it.
class TypingSnapshot {
  TypingSnapshot.now() : _field = _focusedField() {
    _text = _field?.controller.text;
  }

  final EditableText? _field;
  late final String? _text;

  /// Whether somebody has begun to type, or gone to another text field.
  bool get movedOn {
    final now = _focusedField();
    if (now == null) return false;
    return now.focusNode != _field?.focusNode || now.controller.text != _text;
  }

  static EditableText? _focusedField() => FocusManager
      .instance
      .primaryFocus
      ?.context
      ?.findAncestorWidgetOfExactType<EditableText>();
}
