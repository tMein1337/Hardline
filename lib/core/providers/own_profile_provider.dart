// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import 'injected_providers.dart';
import 'login_state_provider.dart';

/// The signed-in user's own display name and avatar, for the sidebar footer.
///
/// Not tied to the sync tick: a profile change is rare and the fetch hits the
/// network, so recomputing it on every sync would be wasteful.
///
/// Keyed on [ownUserIdProvider] so that signing out and in as somebody else on
/// the same `Client` fetches the new user's profile instead of keeping the old
/// one (which `accountSyncProvider` would then store under the new account).
/// A token renewal leaves the id unchanged and so triggers no refetch.
final ownProfileProvider = FutureProvider<Profile?>((ref) async {
  final userId = ref.watch(ownUserIdProvider);
  final client = ref.watch(clientProvider);
  if (userId.isEmpty) return null;
  try {
    return await client.fetchOwnProfile();
  } catch (_) {
    // Falls back to rendering the user id.
    return null;
  }
});

/// The full Matrix id, e.g. `@alice:example.org`.
///
/// Watches the login state as well as the client: the `Client` is kept across
/// signing out of the last account, so the id changes without it.
final ownUserIdProvider = Provider<String>((ref) {
  ref.watch(loginStateProvider);
  return ref.watch(clientProvider).userID ?? '';
});
