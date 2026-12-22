// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// "Put the caret in this composer." Compared by identity, so that asking
/// twice for the same one is two requests.
class ComposerFocusRequest {
  const ComposerFocusRequest(this.scope);

  /// See `composerScopeKey`.
  final String scope;
}

/// The pending request, if any.
///
/// A request rather than a focus node: the composer may not exist yet, since
/// opening a room or a thread builds a new one. That composer takes the
/// request, and clears it, once it is on screen.
class ComposerFocus extends Notifier<ComposerFocusRequest?> {
  @override
  ComposerFocusRequest? build() => null;

  void request(String scope) => state = ComposerFocusRequest(scope);

  void clear() => state = null;
}

final composerFocusProvider =
    NotifierProvider<ComposerFocus, ComposerFocusRequest?>(ComposerFocus.new);
