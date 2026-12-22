// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Text something outside the composer wants typed into it, such as a
/// mention picked on a profile card.
@immutable
class ComposerInsertion {
  const ComposerInsertion({
    required this.roomId,
    required this.text,
    required this.serial,
  });

  final String roomId;
  final String text;

  /// Distinguishes two identical requests in a row.
  final int serial;
}

/// The latest insertion request. The open room's composer listens and puts
/// the text in at its cursor. One that only appears because of the request
/// (the call's chat in the side card) picks it up with [takePending].
class ComposerInsert extends Notifier<ComposerInsertion?> {
  /// Serial of the last request a composer has put in.
  int _taken = 0;

  @override
  ComposerInsertion? build() => null;

  void insert(String roomId, String text) => state = ComposerInsertion(
    roomId: roomId,
    text: text,
    serial: (state?.serial ?? 0) + 1,
  );

  /// A composer has put [insertion] in.
  void markTaken(ComposerInsertion insertion) => _taken = insertion.serial;

  /// The request for [roomId] that no composer was there to put in, if any;
  /// from then on it counts as put in.
  ComposerInsertion? takePending(String roomId) {
    final pending = state;
    if (pending == null ||
        pending.roomId != roomId ||
        pending.serial == _taken) {
      return null;
    }
    markTaken(pending);
    return pending;
  }
}

final composerInsertProvider =
    NotifierProvider<ComposerInsert, ComposerInsertion?>(ComposerInsert.new);
