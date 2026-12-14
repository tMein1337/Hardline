// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/login_state_provider.dart';

/// Per account: which direct chats one person pinned is nobody else's
/// business on a shared computer.
String _prefsKeyFor(String userId) => 'pinned_dms_v1:$userId';

/// Direct chats pinned to the spaces dock, in the order they were pinned.
///
/// Direct chats live under Home; a pinned one also gets an entry of its own
/// in the dock, so the people you talk to most are one click away from
/// anywhere.
class PinnedDmsController extends Notifier<List<String>> {
  @override
  List<String> build() {
    // See `VoicePrefsController`: the client never changes, the login does.
    ref.watch(loginStateProvider);
    final userId = ref.watch(clientProvider).userID;
    if (userId == null) return const [];
    return ref.watch(prefsProvider).getStringList(_prefsKeyFor(userId)) ??
        const [];
  }

  bool isPinned(String roomId) => state.contains(roomId);

  Future<void> toggle(String roomId) async {
    final userId = ref.read(clientProvider).userID;
    if (userId == null) return;
    state = isPinned(roomId)
        ? [
            for (final id in state)
              if (id != roomId) id,
          ]
        : [...state, roomId];
    await ref.read(prefsProvider).setStringList(_prefsKeyFor(userId), state);
  }
}

final pinnedDmsProvider = NotifierProvider<PinnedDmsController, List<String>>(
  PinnedDmsController.new,
);
