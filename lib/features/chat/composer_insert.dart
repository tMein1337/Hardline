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
/// the text in at its cursor.
class ComposerInsert extends Notifier<ComposerInsertion?> {
  @override
  ComposerInsertion? build() => null;

  void insert(String roomId, String text) => state = ComposerInsertion(
    roomId: roomId,
    text: text,
    serial: (state?.serial ?? 0) + 1,
  );
}

final composerInsertProvider =
    NotifierProvider<ComposerInsert, ComposerInsertion?>(ComposerInsert.new);
