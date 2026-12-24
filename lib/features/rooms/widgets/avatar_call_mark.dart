// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/join_voice_action.dart';
import '../../voice/voice_participants_provider.dart';
import '../room_list_item.dart';

/// The green phone on the avatar of a chat pinned to the top, while a call
/// runs there that we are not in: a click joins it.
///
/// Only then: a call is started from the chat's header. The pinned face has
/// no row in the list, so without this the call would go unseen.
class AvatarCallMark extends ConsumerWidget {
  const AvatarCallMark({super.key, required this.room, required this.surface});

  /// Outer size, ring included.
  static const size = 24.0;

  final RoomListItem room;

  /// What the avatar lies on: the ring that sets the mark off from it.
  final Color surface;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(voiceParticipantsProvider(room.id)).isEmpty) {
      return const SizedBox.shrink();
    }
    final controller = ref.watch(callControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.isInCallFor(room.id)) return const SizedBox.shrink();
        return Hoverable(
          key: Key('avatar_call_${room.id}'),
          onTap: () => joinVoiceCall(context, room.id, room.voiceJoinability),
          builder: (context, hovered) => AppTooltip(
            message: joinCallTooltip(room.voiceJoinability, live: true),
            // Holding the avatar opens the person, also on the phone.
            triggerMode: TooltipTriggerMode.manual,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: context.colors.voiceConnected,
                shape: BoxShape.circle,
                border: Border.all(color: surface, width: 2),
              ),
              child: Icon(Icons.call, size: hovered ? 14 : 12, color: surface),
            ),
          ),
        );
      },
    );
  }
}
