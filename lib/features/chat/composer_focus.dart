// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// "Put the caret in this composer." Compared by identity, so that asking
/// twice for the same one is two requests.
class ComposerFocusRequest {
  ComposerFocusRequest(this.scope, {this.focusBefore}) : _at = DateTime.now();

  /// See `composerScopeKey`.
  final String scope;

  /// What had the focus when this began. A text field that got it since means
  /// that somebody is typing there by now, and the caret stays with them.
  final FocusNode? focusBefore;

  final DateTime _at;

  /// Whether the composer came too late, for instance because a call covered
  /// the chat: nobody expects the caret to move any more.
  bool get expired =>
      DateTime.now().difference(_at) > const Duration(seconds: 5);
}

/// Whether a text field other than [before] has the focus now.
bool typingSince(FocusNode? before) {
  final now = FocusManager.instance.primaryFocus;
  if (now == null || now == before) return false;
  final context = now.context;
  return context != null &&
      context.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// The pending request, if any.
///
/// A request rather than a focus node: the composer may not exist yet, since
/// opening a room or a thread builds a new one. That composer takes the
/// request, and clears it, once it is on screen.
class ComposerFocus extends Notifier<ComposerFocusRequest?> {
  int _turn = 0;

  @override
  ComposerFocusRequest? build() => null;

  /// Drops what is pending and starts something that may end in a [request].
  /// The number it returns is good until the next call, see [isLatest].
  int begin() {
    state = null;
    return ++_turn;
  }

  bool isLatest(int turn) => turn == _turn;

  void request(ComposerFocusRequest request) => state = request;

  void clear() => state = null;
}

final composerFocusProvider =
    NotifierProvider<ComposerFocus, ComposerFocusRequest?>(ComposerFocus.new);
