// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'jump_answer.dart';

/// "Put the caret into the composer of this room, once it is there."
class ComposerFocusRequest {
  ComposerFocusRequest(this.roomId, this.typing) : _at = DateTime.now();

  final String roomId;

  /// Since the room was picked: whoever types elsewhere keeps the caret.
  final TypingWatch typing;
  final DateTime _at;

  /// Whether the chat came long after it was asked for, for instance because
  /// a call covered it. Nobody expects the caret to move then.
  bool get stale => DateTime.now().difference(_at) > const Duration(seconds: 5);
}

/// The pending request, if any. It outlives the call that opens the room,
/// whose composer usually does not exist yet; the composer clears it.
class ComposerFocus extends Notifier<ComposerFocusRequest?> {
  @override
  ComposerFocusRequest? build() => null;

  void request(String roomId, TypingWatch typing) =>
      state = ComposerFocusRequest(roomId, typing);

  void clear() => state = null;
}

final composerFocusProvider =
    NotifierProvider<ComposerFocus, ComposerFocusRequest?>(ComposerFocus.new);
