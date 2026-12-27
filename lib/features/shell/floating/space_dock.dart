// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../spaces/space_rail.dart';
import 'dock_button.dart';
import 'dock_entries_provider.dart';
import 'dock_spaces_zone.dart';
import 'first_start_tour.dart';
import 'pin_zones.dart';
import 'floating_card.dart';
import 'shell_prefs.dart';
import '../../../l10n/l10n.dart';

/// Width of the dock card.
const kDockWidth = 64.0;

/// The floating layouts' spaces dock: Home, what is pinned to it
/// ([DockPinZone]), the spaces and any invitations ([DockSpacesZone]), then
/// pinning and adding a space at the bottom.
class SpaceDock extends ConsumerWidget {
  const SpaceDock({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(dockEntriesProvider)[0];
    final autoHide = ref.watch(dockAutoHideShownProvider);

    final list = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      // Everything in it stays mounted while it scrolls, as a drag needs.
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                children: [
                  DockEntry(space: home),
                  const DockPinZone(),
                ],
              ),
            ),
          ),
          // Down to the end of the dock: a space let go below the last one
          // goes last.
          const SliverFillRemaining(
            hasScrollBody: false,
            child: DockSpacesZone(),
          ),
        ],
      ),
    );

    return FloatingCard(
      child: SizedBox(
        width: kDockWidth,
        child: Column(
          children: [
            Expanded(child: list),
            const DockRule(),
            _DockTool(
              key: const Key('dock_pin'),
              icon: autoHide ? Icons.push_pin_outlined : Icons.push_pin,
              label: autoHide ? l10n.keepSpacesOpen : l10n.hideSpaces,
              active: !autoHide,
              onTap: () =>
                  ref.read(shellPrefsProvider.notifier).toggleDockPinned(),
            ),
            TourTarget(
              step: TourStep.join,
              child: _DockTool(
                key: const Key('dock_add_space'),
                icon: Icons.add,
                label: l10n.addSpace,
                onTap: () => AddSpaceDialog.show(context),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

class _DockTool extends StatelessWidget {
  const _DockTool({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return AppTooltip(
      side: TooltipSide.right,
      message: label,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: AnimatedScale(
            scale: hovered ? 1.1 : 1,
            duration: const Duration(milliseconds: 180),
            child: Container(
              width: 42,
              height: 32,
              decoration: ShapeDecoration(
                color: active || hovered ? colors.listItemHover : null,
                shape: shapes.rounded(
                  (shapes.cardRadius * 0.7).clamp(6.0, 16.0).toDouble(),
                ),
              ),
              child: Icon(
                icon,
                size: 18,
                color: active || hovered ? colors.textHeader : colors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
