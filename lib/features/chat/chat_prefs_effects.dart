// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/util/time_format.dart' as time_format;
import '../people/own_status.dart';
import 'chat_prefs.dart';

/// Hands the chat settings that live outside any widget to where they act:
/// the clock format, whether read receipts are public, and presence.
///
/// Watched once by the app router, so it runs for as long as anybody is
/// signed in and again for each account switched to.
final chatPrefsEffectsProvider = Provider<void>((ref) {
  final client = ref.watch(clientProvider);
  final prefs = ref.watch(chatPrefsProvider);

  time_format.use24HourClock = prefs.use24HourClock;
  // `Room.setReadMarker` always sends the private receipt and adds the
  // public one only when this is set.
  client.receiptsPublicByDefault = prefs.publicReceipts;
  // Reading the status applies it, presence switch included.
  if (client.userID != null) ref.watch(ownStatusProvider);
});
