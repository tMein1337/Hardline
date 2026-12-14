// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../theme/color_slots.dart';
import 'dart:ui';
import '../../l10n/l10n.dart';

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
    PresenceType.online => (l10n.online, colors.success),
    PresenceType.unavailable => (l10n.away, colors.warning),
    _ => (l10n.offlineHidden, colors.textFaint),
  };
}
