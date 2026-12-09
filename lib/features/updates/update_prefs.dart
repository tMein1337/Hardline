// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import 'release_feed.dart';

/// Flat, not per account: which builds this installation follows has nothing
/// to do with who is signed in.
const _prefsKey = 'update_prefs_v1';

/// How this installation looks for new versions.
@immutable
class UpdatePrefsState {
  const UpdatePrefsState({
    this.checkAutomatically = true,
    this.channel = UpdateChannel.stable,
    this.skippedVersion,
  });

  factory UpdatePrefsState.fromJson(Map<String, Object?> json) {
    final auto = json['checkAutomatically'];
    final channel = json['channel'];
    final skipped = json['skippedVersion'];
    return UpdatePrefsState(
      checkAutomatically: auto is bool ? auto : true,
      // Anything unreadable falls back to stable: a pre-release has to be
      // something somebody asked for.
      channel: UpdateChannel.values.firstWhere(
        (c) => c.name == channel,
        orElse: () => UpdateChannel.stable,
      ),
      skippedVersion: skipped is String ? skipped : null,
    );
  }

  /// Ask GitHub for new releases shortly after start and every few hours.
  ///
  /// On by default, because an out-of-date Matrix client is an out-of-date
  /// encryption implementation. The request carries nothing about the user;
  /// PRIVACY.md says what GitHub sees. A manual check works either way.
  final bool checkAutomatically;

  final UpdateChannel channel;

  /// A version the user said "not now" to. Its banner stays away; a newer
  /// version brings it back, and the settings pane still lists it.
  final String? skippedVersion;

  UpdatePrefsState copyWith({
    bool? checkAutomatically,
    UpdateChannel? channel,
    String? Function()? skippedVersion,
  }) => UpdatePrefsState(
    checkAutomatically: checkAutomatically ?? this.checkAutomatically,
    channel: channel ?? this.channel,
    skippedVersion: skippedVersion != null
        ? skippedVersion()
        : this.skippedVersion,
  );

  Map<String, Object?> toJson() => {
    'checkAutomatically': checkAutomatically,
    'channel': channel.name,
    if (skippedVersion != null) 'skippedVersion': skippedVersion,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UpdatePrefsState &&
          checkAutomatically == other.checkAutomatically &&
          channel == other.channel &&
          skippedVersion == other.skippedVersion;

  @override
  int get hashCode => Object.hash(checkAutomatically, channel, skippedVersion);
}

/// Owns [UpdatePrefsState] and persists it. Same shape as the security prefs.
class UpdatePrefsController extends Notifier<UpdatePrefsState> {
  @override
  UpdatePrefsState build() {
    final raw = ref.watch(prefsProvider).getString(_prefsKey);
    if (raw == null) return const UpdatePrefsState();
    try {
      return UpdatePrefsState.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (error, stack) {
      debugPrint('Ignoring unreadable update prefs: $error\n$stack');
      return const UpdatePrefsState();
    }
  }

  Future<void> setCheckAutomatically(bool value) =>
      _persist(state.copyWith(checkAutomatically: value));

  Future<void> setChannel(UpdateChannel channel) =>
      _persist(state.copyWith(channel: channel));

  Future<void> skip(String? version) =>
      _persist(state.copyWith(skippedVersion: () => version));

  Future<void> _persist(UpdatePrefsState next) async {
    state = next;
    await ref
        .read(prefsProvider)
        .setString(_prefsKey, jsonEncode(next.toJson()));
  }
}

final updatePrefsProvider =
    NotifierProvider<UpdatePrefsController, UpdatePrefsState>(
      UpdatePrefsController.new,
    );
