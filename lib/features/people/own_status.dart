// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/providers/login_state_provider.dart';
import '../../theme/color_slots.dart';
import '../chat/chat_prefs.dart';
import '../../l10n/l10n.dart';

/// What you tell others about yourself.
enum StatusKind {
  online,
  away,
  doNotDisturb,
  invisible;

  const StatusKind();

  String get label => switch (this) {
    StatusKind.online => l10n.online,
    StatusKind.away => l10n.away,
    StatusKind.doNotDisturb => l10n.doNotDisturb,
    StatusKind.invisible => l10n.appearOffline,
  };

  String get hint => switch (this) {
    StatusKind.online => l10n.othersSeeActive,
    StatusKind.away => l10n.hereButNotScreen,
    StatusKind.doNotDisturb => l10n.shownAwayHardlineStops,
    StatusKind.invisible => l10n.canUseHardlineNormal,
  };

  /// What the homeserver is told. Matrix has no "do not disturb": it is sent
  /// as away, and the rest of it — no notifications — happens here.
  PresenceType get presence => switch (this) {
    online => PresenceType.online,
    away || doNotDisturb => PresenceType.unavailable,
    invisible => PresenceType.offline,
  };

  Color colorIn(AppPalette colors) => switch (this) {
    online => colors.success,
    away => colors.warning,
    doNotDisturb => colors.danger,
    invisible => colors.textFaint,
  };
}

@immutable
class OwnStatus {
  const OwnStatus({this.kind = StatusKind.online, this.message = ''});

  final StatusKind kind;

  /// A line of text shown with your status; empty for none.
  final String message;

  OwnStatus copyWith({StatusKind? kind, String? message}) =>
      OwnStatus(kind: kind ?? this.kind, message: message ?? this.message);

  Map<String, Object?> toJson() => {'kind': kind.name, 'message': message};

  factory OwnStatus.fromJson(Map<String, Object?> json) => OwnStatus(
    kind:
        StatusKind.values.where((k) => k.name == json['kind']).firstOrNull ??
        StatusKind.online,
    message: json['message'] is String ? json['message']! as String : '',
  );

  @override
  bool operator ==(Object other) =>
      other is OwnStatus && other.kind == kind && other.message == message;

  @override
  int get hashCode => Object.hash(kind, message);
}

String _prefsKeyFor(String userId) => 'own_status_v1:$userId';

/// Your status, per account, kept on this computer and sent to the
/// homeserver.
///
/// Every sync also carries it (`Client.syncPresence`), because a sync that
/// said "online" would otherwise undo an "Away" set a moment earlier.
class OwnStatusController extends Notifier<OwnStatus> {
  @override
  OwnStatus build() {
    ref.watch(loginStateProvider);
    final client = ref.watch(clientProvider);
    final userId = client.userID;
    if (userId == null) return const OwnStatus();

    var status = const OwnStatus();
    final raw = ref.watch(prefsProvider).getString(_prefsKeyFor(userId));
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, Object?>) {
          status = OwnStatus.fromJson(decoded);
        }
      } catch (_) {
        // Unreadable: online, as for any new account.
      }
    }
    final share = ref.watch(
      chatPrefsProvider.select((prefs) => prefs.sharePresence),
    );
    client.syncPresence = share ? status.kind.presence : PresenceType.offline;
    // Switching sharing on or off has to reach the server now, not with the
    // next status change. Only on a change: a rebuild for any other reason
    // (a new account, a status set) already says what it has to.
    ref.listen(chatPrefsProvider.select((prefs) => prefs.sharePresence), (
      before,
      now,
    ) {
      if (before == now) return;
      unawaited(_tellServer(state, share: now));
    });
    return status;
  }

  /// Stores [next] and tells the homeserver. A refusal (some servers switch
  /// presence off) is not an error worth interrupting anyone for.
  Future<void> set(OwnStatus next) async {
    final client = ref.read(clientProvider);
    final userId = client.userID;
    if (userId == null || next == state) return;
    state = next;
    final share = ref.read(chatPrefsProvider).sharePresence;
    client.syncPresence = share ? next.kind.presence : PresenceType.offline;
    await ref
        .read(prefsProvider)
        .setString(_prefsKeyFor(userId), jsonEncode(next.toJson()));
    await _tellServer(next, share: share);
  }

  /// With sharing off the server is told "offline" and no status message,
  /// whatever is chosen here: the choice is kept for when it is on again.
  Future<void> _tellServer(OwnStatus status, {required bool share}) async {
    final client = ref.read(clientProvider);
    final userId = client.userID;
    if (userId == null) return;
    client.syncPresence = share ? status.kind.presence : PresenceType.offline;
    try {
      await client.setPresence(
        userId,
        share ? status.kind.presence : PresenceType.offline,
        statusMsg: !share || status.message.isEmpty ? null : status.message,
      );
    } catch (error) {
      debugPrint('Could not set presence: $error');
    }
  }
}

final ownStatusProvider = NotifierProvider<OwnStatusController, OwnStatus>(
  OwnStatusController.new,
);
