// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../core/util/time_format.dart';
import '../../theme/theme_context.dart';
import 'search_index.dart';
import '../common/emoji_text.dart';

/// [text] split at the hit markers: (part, isHit) pairs.
List<(String, bool)> splitHits(String text) {
  final parts = <(String, bool)>[];
  var rest = text;
  while (rest.isNotEmpty) {
    final start = rest.indexOf(kHitStart);
    if (start < 0) {
      parts.add((rest, false));
      break;
    }
    if (start > 0) parts.add((rest.substring(0, start), false));
    final end = rest.indexOf(kHitEnd, start + 1);
    if (end < 0) {
      parts.add((rest.substring(start + 1), true));
      break;
    }
    parts.add((rest.substring(start + 1, end), true));
    rest = rest.substring(end + 1);
  }
  return [
    for (final p in parts)
      if (p.$1.isNotEmpty) p,
  ];
}

/// Text with the hits marked: a soft accent behind them, the text itself
/// kept in the normal colour so it stays readable on every theme.
class HitText extends StatelessWidget {
  const HitText(this.text, {super.key, required this.style, this.maxLines});

  final String text;
  final TextStyle style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hit = style.copyWith(
      color: colors.textPrimary,
      fontWeight: FontWeight.w600,
      background: Paint()..color = colors.accent.withValues(alpha: 0.3),
    );
    return Text.rich(
      TextSpan(
        children: [
          for (final (part, isHit) in splitHits(text))
            ...emojiSpans(part, style: isHit ? hit : null),
        ],
      ),
      style: style,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}

/// When a hit was sent, as the chat itself writes it.
String searchDate(int millis) =>
    formatMessageTimestamp(DateTime.fromMillisecondsSinceEpoch(millis));
