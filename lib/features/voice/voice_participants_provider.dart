// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/matrix/hardline_client.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../core/util/snapshot_list.dart';
import 'matrix_rtc_membership.dart';
import 'voice_expiry_tick_provider.dart';
import 'voice_participant.dart';
import '../../core/util/display_name.dart';

/// Who is in this room's call, whether or not we have joined it.
///
/// Family-per-room, mirroring `roomHeaderProvider`, so a call starting in one
/// room does not rebuild every other room's tile.
final voiceParticipantsProvider =
    Provider.family<ListSnapshot<VoiceParticipant>, String>((ref, roomId) {
      // Two independent reasons the answer changes: someone published or
      // cleared a membership (sync), or one aged out (wall clock).
      ref.watch(matrixTickProvider);
      ref.watch(voiceExpiryTickProvider);

      final client = ref.watch(clientProvider);
      final room = roomToShow(client, roomId);
      if (room == null) return const ListSnapshot.empty();

      // One row per person: someone connected from phone and desktop is still
      // one person in the channel, and two identical rows would read as a bug.
      final byUser = <String, List<MatrixRtcMembership>>{};
      for (final membership in liveMembershipsOf(room)) {
        byUser.putIfAbsent(membership.userId, () => []).add(membership);
      }

      // Sorted by user id so the list is stable. Sorting by timestamp would
      // reshuffle on every membership refresh, producing an unequal snapshot
      // and repainting the sidebar for no visible reason.
      final userIds = byUser.keys.toList()..sort();

      return ListSnapshot([
        for (final userId in userIds)
          VoiceParticipant(
            userId: userId,
            // Sorted so the snapshot stays stable across heartbeats, for the
            // same reason the user list is sorted.
            deviceIds: byUser[userId]!.map((m) => m.deviceId).toSet().toList()
              ..sort(),
            displayName: displaySafeName(
              room.unsafeGetUserFromMemoryOrFallback(userId).calcDisplayname(),
            ),
            avatarMxc: room
                .unsafeGetUserFromMemoryOrFallback(userId)
                .avatarUrl
                ?.toString(),
            isSelf: userId == client.userID,
            // Any device of theirs. Somebody listening on one machine is
            // listening, whatever the other one says.
            deafened: byUser[userId]!.any((m) => m.deafened),
            // All of them: one open microphone is enough to be heard.
            muted: byUser[userId]!.every((m) => m.muted),
            streams: _streamsOf(byUser[userId]!),
          ),
      ]);
    });

/// Whether a call runs in this room that this device could join: somebody is
/// in it, not counting this device itself. For a moment after hanging up, our
/// own membership is still there, and that is no call to go back to.
final joinableCallRunningProvider = Provider.family<bool, String>((
  ref,
  roomId,
) {
  final ownDevice = ref.watch(clientProvider).deviceID;
  return ref
      .watch(voiceParticipantsProvider(roomId))
      .items
      .any((p) => !p.isSelf || p.deviceIds.any((id) => id != ownDevice));
});

/// Everything any of their devices says it sends, or null when none of them
/// says (another client).
Set<String>? _streamsOf(List<MatrixRtcMembership> memberships) {
  Set<String>? all;
  for (final m in memberships) {
    if (m.streams case final streams?) (all ??= {}).addAll(streams);
  }
  return all;
}
