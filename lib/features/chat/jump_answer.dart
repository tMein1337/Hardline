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

  /// Whether the caret is in the composer.
  bool get focused => _composer?.focused ?? false;

  void answer(Event? event) => _composer?.answer(event);
}

abstract interface class JumpAnswerHandler {
  bool get focused;

  /// Takes the caret, and answers [event] as [answerIn] has it.
  void answer(Event? event);
}

/// A composer on screen, as far as others need to know what is in it.
abstract interface class LiveComposer {
  /// See `composerScopeKey`.
  String get scope;

  /// Whether text or a recording is in it.
  bool get hasUnsent;

  /// Whether the caret is in it.
  bool get focused;

  /// Whether the card or page it is on has been closed and is only fading.
  bool get closing;

  /// The chat window it is in, or null for the main window.
  int? get windowViewId;
}

/// Every composer on screen, and how often something was typed or sent in
/// any of them.
class LiveComposers {
  final Set<LiveComposer> all = {};
  int touches = 0;

  /// The same for each window, but only what somebody did there just then.
  final Map<int?, int> touchesIn = {};

  /// With [handedOver], the text was typed before, in the text field of a
  /// direct chat still being made.
  void touch(int? viewId, {bool handedOver = false}) {
    touches++;
    if (handedOver) return;
    touchesIn.update(viewId, (n) => n + 1, ifAbsent: () => 1);
  }

  /// The composers that files are being picked for, once for each file dialog,
  /// until its files are in the tray.
  final List<LiveComposer> picking = [];

  /// Whether one on screen in the window [viewId] waits for its files. Coming
  /// back leaves the caret alone that long: it belongs to that composer.
  bool picksIn(int? viewId) =>
      picking.any((c) => c.windowViewId == viewId && all.contains(c));
}

final liveComposersProvider = Provider<LiveComposers>((ref) => LiveComposers());

/// Whether something is waiting in the composer [scope] that must not end up
/// as an answer to another message than it was written for.
///
/// What the composers show decides; the stored draft only where there is
/// none, since drafts can be switched off. The same goes for a composer about
/// to be [rebuilt].
bool unsentIn(WidgetRef ref, String scope, {bool rebuilt = false}) {
  if (ref.read(composerTargetsProvider)[scope] is EditTarget ||
      ref.read(roomAttachmentsProvider(scope)).isNotEmpty ||
      ref.read(roomPollDraftProvider(scope)) != null) {
    return true;
  }
  final composers = ref
      .read(liveComposersProvider)
      .all
      .where((c) => c.scope == scope && !c.closing);
  if (rebuilt || composers.isEmpty) {
    return ref.read(roomDraftProvider(scope)).trim().isNotEmpty;
  }
  return composers.any((c) => c.hasUnsent);
}

/// Has the composer [scope] answer [event], unless something unsent is in
/// there. An [event] that is unknown or cannot be answered leaves it
/// answering nothing, rather than the message jumped to before; a reply
/// somebody chose stays then. Otherwise the jump wins over it, since asking
/// for this message came later.
void answerIn(
  WidgetRef ref,
  String scope,
  Event? event, {
  bool rebuilt = false,
}) {
  if (unsentIn(ref, scope, rebuilt: rebuilt)) return;
  final targets = ref.read(composerTargetsProvider.notifier);
  final now = ref.read(composerTargetsProvider)[scope];
  // Chosen for this very message: stays chosen.
  if (event != null && now?.event.eventId == event.eventId) return;
  if (event != null && canAnswer(event)) {
    targets.replyTo(event, scope: scope, automatic: true);
  } else if (ref.read(composerTargetsProvider)[scope] case ReplyTarget(
    automatic: true,
  )) {
    targets.clear(scope);
  }
}

/// Ends the replies a jump or the preview suggested in [roomId], in the room
/// and in its threads. What is unsent keeps the message it was written for.
void endSuggestions(WidgetRef ref, String roomId, {bool rebuilt = false}) {
  for (final scope in ref.read(composerTargetsProvider).keys.toList()) {
    if (isComposerOf(scope, roomId)) {
      answerIn(ref, scope, null, rebuilt: rebuilt);
    }
  }
}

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

/// Whether somebody has gone on typing since this was made. Made as the
/// search card closes: what counts is where the focus is after the frame, by
/// when the card has handed it back.
class TypingWatch {
  TypingWatch(WidgetRef ref) : this._(ref.read(liveComposersProvider));

  TypingWatch._(this._live) : _touches = _live.touches {
    WidgetsBinding.instance.endOfFrame.then(
      (_) => _before = TypingSnapshot.now(),
    );
  }

  final LiveComposers _live;
  final int _touches;
  TypingSnapshot? _before;

  bool get movedOn => _touches != _live.touches || (_before?.movedOn ?? false);
}
