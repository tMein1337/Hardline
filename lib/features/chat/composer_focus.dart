// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// "Put the caret into the composer of this room, once it is there."
class ComposerFocusRequest {
  ComposerFocusRequest(this.roomId) : _at = DateTime.now();

  final String roomId;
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

  void request(String roomId) => state = ComposerFocusRequest(roomId);

  void clear() => state = null;
}

final composerFocusProvider =
    NotifierProvider<ComposerFocus, ComposerFocusRequest?>(ComposerFocus.new);
