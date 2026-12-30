// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// "Put the caret into the composer of this room, once it is there."
class ComposerFocusRequest {
  ComposerFocusRequest(
    this.roomId, {
    required this.unless,
    this.returning = false,
  }) : _at = DateTime.now();

  final String roomId;

  /// Asked when the composer is about to take the caret: whether to leave it
  /// where it is after all, for instance with somebody typing.
  final bool Function() unless;

  /// Whether nobody picked the room: its window came to the front.
  final bool returning;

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

  /// When a window of the app last came to the front, or a file dialog over
  /// it closed.
  DateTime? get returnedAt => _returnedAt;
  DateTime? _returnedAt;
  set returnedAt(DateTime? value) {
    _returnedAt = value;
    returnedTo = null;
  }

  /// The scope of the composer that got the caret by that, if one did.
  String? returnedTo;

  void request(
    String roomId, {
    required bool Function() unless,
    bool returning = false,
  }) => state = ComposerFocusRequest(
    roomId,
    unless: unless,
    returning: returning,
  );

  void clear() => state = null;
}

final composerFocusProvider =
    NotifierProvider<ComposerFocus, ComposerFocusRequest?>(ComposerFocus.new);

/// Not pressed for their own sake, or only told of on coming back.
final modifierKeys = {
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.altGraph,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
  LogicalKeyboardKey.capsLock,
  LogicalKeyboardKey.numLock,
  LogicalKeyboardKey.scrollLock,
};
