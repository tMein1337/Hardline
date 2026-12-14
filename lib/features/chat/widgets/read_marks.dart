// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../core/util/time_format.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/mx_avatar.dart';
import '../read_receipts.dart';
import '../../../l10n/l10n.dart';

/// Avatars drawn before the "+N".
const _maxFaces = 3;

/// Names listed in the tooltip before "and N more".
const _maxNames = 15;

const _faceSize = 14.0;
const _faceGap = 2.0;

/// Width every message row keeps free at its right edge while read receipts
/// are shown.
///
/// Reserved on every row, not only on the ones that carry marks: a receipt
/// moves on every read, and a row that only made room when one landed on it
/// would rewrap its text each time somebody caught up.
const kReadMarksGutter =
    _maxFaces * _faceSize + (_maxFaces - 1) * _faceGap + 26.0;

/// Who has read up to this message: a few small avatars, the rest as a count,
/// and every name with its time in the tooltip.
class ReadMarks extends StatelessWidget {
  const ReadMarks({super.key, required this.room, required this.marks});

  final Room room;

  /// Newest first, as `placeReadMarks` orders them.
  final List<ReadMark> marks;

  @override
  Widget build(BuildContext context) {
    if (marks.isEmpty) return const SizedBox.shrink();

    final people = [
      for (final mark in marks)
        (mark: mark, user: room.unsafeGetUserFromMemoryOrFallback(mark.userId)),
    ];
    String nameOf(User user) => displaySafeName(user.calcDisplayname());

    final lines = [
      for (final person in people.take(_maxNames))
        '${nameOf(person.user)} · '
            '${formatMessageTimestamp(person.mark.time.toLocal())}',
      if (people.length > _maxNames)
        l10n.maxnamescountMore(people.length - _maxNames),
    ];
    final extra = people.length - _maxFaces;

    return AppTooltip(
      key: const Key('read_marks'),
      side: TooltipSide.above,
      message: l10n.readLines(lines.join('\n')),
      child: Semantics(
        label: l10n.readPeopleCount(people.length),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, person) in people.take(_maxFaces).indexed) ...[
              if (index > 0) const SizedBox(width: _faceGap),
              MxAvatar(
                name: nameOf(person.user),
                seed: person.mark.userId,
                mxcUri: person.user.avatarUrl?.toString(),
                size: _faceSize,
              ),
            ],
            if (extra > 0)
              Padding(
                padding: const EdgeInsets.only(left: 3),
                child: Text(
                  '+$extra',
                  style: context.text.timestamp.copyWith(
                    fontSize: context.text.sized(10),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
