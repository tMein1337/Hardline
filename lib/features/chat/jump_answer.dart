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

  /// Takes the caret, and answers [event] unless something unsent is in
  /// there, see [unsentIn].
  void answer(Event? event);
}

/// A composer on screen, as far as others need to know what is in it.
abstract interface class LiveComposer {
  /// See `composerScopeKey`.
  String get scope;

  /// Whether text or a recording is in it. Drafts do not always say so: they
  /// can be switched off.
  bool get hasUnsent;
}

/// Every composer on screen.
final liveComposersProvider = Provider<Set<LiveComposer>>((ref) => {});

/// Whether something is waiting in the composer [scope] that must not end up
/// as an answer to another message than it was written for.
bool unsentIn(WidgetRef ref, String scope) =>
    ref.read(composerTargetsProvider)[scope] is EditTarget ||
    ref.read(roomDraftProvider(scope)).trim().isNotEmpty ||
    ref.read(roomAttachmentsProvider(scope)).isNotEmpty ||
    ref.read(roomPollDraftProvider(scope)) != null ||
    ref
        .read(liveComposersProvider)
        .any((composer) => composer.scope == scope && composer.hasUnsent);

/// Whether [event] can be answered at all.
bool canAnswer(Event event) => event.status.isSent && !event.redacted;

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
