// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Text something outside the composer wants typed into it, such as a
/// mention picked on a profile card.
@immutable
class ComposerInsertion {
  const ComposerInsertion({
    required this.roomId,
    required this.text,
    required this.serial,
    this.unsent = false,
    this.cursor,
    this.keptNames = const {},
  });

  final String roomId;
  final String text;

  /// Whether it is a message begun elsewhere, which goes below what is being
  /// written here rather than to the cursor, and not into an edit.
  final bool unsent;

  /// Where the cursor was in an [unsent] text that was being typed, which then
  /// goes on here; null leaves cursor and focus alone.
  final TextSelection? cursor;

  /// The emoji names in an [unsent] text that are to stay text.
  final Set<String> keptNames;

  /// Distinguishes two identical requests in a row.
  final int serial;
}

/// The latest insertion request. The open room's composer listens and puts
/// the text in at its cursor.
class ComposerInsert extends Notifier<ComposerInsertion?> {
  @override
  ComposerInsertion? build() => null;

  void insert(
    String roomId,
    String text, {
    bool unsent = false,
    TextSelection? cursor,
    Set<String> keptNames = const {},
  }) => state = ComposerInsertion(
    roomId: roomId,
    text: text,
    serial: (state?.serial ?? 0) + 1,
    unsent: unsent,
    cursor: cursor,
    keptNames: keptNames,
  );
}

final composerInsertProvider =
    NotifierProvider<ComposerInsert, ComposerInsertion?>(ComposerInsert.new);
