// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../theme/color_slots.dart';
import 'dart:ui';

/// What the homeserver last said about [userId]'s presence.
///
/// Some servers switch presence off; then everyone reads as offline, which is
/// why the profile card words it as "Offline or hidden".
final presenceProvider = FutureProvider.autoDispose
    .family<CachedPresence, String>(
      (ref, userId) => ref.watch(clientProvider).fetchCurrentPresence(userId),
    );

/// Label and dot colour for a presence.
(String, Color) presenceLook(CachedPresence? presence, AppPalette colors) {
  return switch (presence?.presence) {
    PresenceType.online => ('Online', colors.success),
    PresenceType.unavailable => ('Away', colors.warning),
    _ => ('Offline or hidden', colors.textFaint),
  };
}
