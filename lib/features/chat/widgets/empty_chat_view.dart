// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../../l10n/l10n.dart';

/// Placeholder for the chat column when no room is selected.
///
/// Paints no surface of its own: the chosen background lies under the whole
/// window, and in a wide one this column covers only its middle.
class EmptyChatView extends StatelessWidget {
  const EmptyChatView({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.forum_outlined, size: 56, color: colors.textFaint),
          const SizedBox(height: 16),
          Text(l10n.noRoomSelected, style: context.text.title),
          const SizedBox(height: 4),
          Text(l10n.pickRoomLeftStart, style: context.text.subtitle),
        ],
      ),
    );
  }
}
