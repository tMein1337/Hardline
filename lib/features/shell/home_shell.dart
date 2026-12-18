// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/app_layout.dart';
import '../../theme/theme_context.dart';
import '../common/context_card.dart';
import '../phone/phone_layout.dart';
import '../phone/phone_shell.dart';
import '../rooms/room_list_panel.dart';
import '../settings/verification/incoming_verification.dart';
import '../spaces/space_rail.dart';
import '../updates/update_banner.dart';
import '../voice/direct_calls/direct_call_card.dart';
import '../spaces/space_summary.dart';
import 'app_shortcuts.dart';
import 'floating/floating_shell.dart';
import 'selection_providers.dart';
import 'split_chat_area.dart';
import 'widgets/background_workers.dart';
import 'widgets/shell_divider.dart';

/// The main window: the floating layouts, or the legacy three columns (space
/// rail, room list, chat).
///
/// Watches nothing sync-related itself — each column or card subscribes to
/// its own provider, so a change in one cannot repaint the others.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Context cards open where the pointer went down.
    PointerTracker.ensure();
    final layout = ref.watch(layoutProvider);
    // "Other rooms" exists only in the floating layouts; the legacy rail
    // files those rooms under Home, and the chat open there stays open.
    ref.listen(placementLayoutProvider, (_, next) {
      if (!next.isFloating &&
          ref.read(selectedSpaceIdProvider) == kOtherRoomsId) {
        final open = ref.read(selectedRoomIdsProvider)[kOtherRoomsId];
        if (open != null) {
          ref
              .read(selectedRoomIdsProvider.notifier)
              .select(spaceId: kHomeSpaceId, roomId: open);
        }
        ref.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      }
    });

    // Wraps the whole shell so a verification started on another device is
    // answerable from any screen, not only from the settings pane that lists
    // sessions.
    return IncomingVerificationListener(
      child: DirectCallLayer(
        child: Scaffold(
          backgroundColor: context.colors.timelineBackground,
          body: Column(
            children: [
              const UpdateBanner(),
              // Zero-sized. Starts the activity log so it collects from the
              // first sync rather than from the first time somebody opens the
              // Home screen, and drives the sweep that clears badges left behind
              // by calls that have ended. Outside the layouts, so switching
              // layout does not restart it.
              const BackgroundWorkers(),
              Expanded(
                child: AppShortcuts(
                  child: isPhoneLayout(context)
                      ? const PhoneShell()
                      : layout.isFloating
                      ? FloatingShell(layout: layout)
                      : const Row(
                          children: [
                            SpaceRail(),
                            ShellDivider(),
                            RoomListPanel(),
                            ShellDivider(),
                            Expanded(child: SplitChatArea()),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
