// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import 'first_start_tour.dart';
import 'shell_prefs.dart';
import '../../../l10n/l10n.dart';

/// Opens and closes the side card. In the chat header, and on its own over
/// the overviews, which have no header.
class SideCardButton extends ConsumerWidget {
  const SideCardButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    // Stands in for the side card's tabs in the tour while the card is
    // closed.
    return TourTarget(
      step: TourStep.sideCard,
      standIn: true,
      child: IconButton(
        tooltip: l10n.sideCard,
        iconSize: 18,
        visualDensity: VisualDensity.compact,
        isSelected: ref.watch(sideCardShownProvider),
        icon: Icon(Icons.view_sidebar_outlined, color: colors.textMuted),
        selectedIcon: Icon(Icons.view_sidebar, color: colors.textHeader),
        onPressed: () => ref.read(shellPrefsProvider.notifier).toggleSideCard(),
      ),
    );
  }
}
