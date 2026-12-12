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

/// What you tell others about yourself.
enum StatusKind {
  online('Online', 'Others see you as active.'),
  away('Away', 'You are here, but not at the screen.'),
  doNotDisturb(
    'Do not disturb',
    'Shown as away. Hardline stops desktop notifications.',
  ),
  invisible('Appear offline', 'You can use Hardline as normal.');

  const StatusKind(this.label, this.hint);

  final String label;
  final String hint;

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
    client.syncPresence = status.kind.presence;
    return status;
  }

  /// Stores [next] and tells the homeserver. A refusal (some servers switch
  /// presence off) is not an error worth interrupting anyone for.
  Future<void> set(OwnStatus next) async {
    final client = ref.read(clientProvider);
    final userId = client.userID;
    if (userId == null || next == state) return;
    state = next;
    client.syncPresence = next.kind.presence;
    await ref
        .read(prefsProvider)
        .setString(_prefsKeyFor(userId), jsonEncode(next.toJson()));
    try {
      await client.setPresence(
        userId,
        next.kind.presence,
        statusMsg: next.message.isEmpty ? null : next.message,
      );
    } catch (error) {
      debugPrint('Could not set presence: $error');
    }
  }
}

final ownStatusProvider = NotifierProvider<OwnStatusController, OwnStatus>(
  OwnStatusController.new,
);
