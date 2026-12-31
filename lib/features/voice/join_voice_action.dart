// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../people/encryption_down.dart';
import '../people/starting_chats.dart';
import '../../core/matrix/plain_sends.dart';
import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../common/notice.dart';
import '../rooms/room_list_item.dart';
import 'call_controller_provider.dart';
import 'voice_joinability.dart';
import 'voice_participants_provider.dart';
import 'voice_prefs_controller.dart';
import '../../l10n/l10n.dart';

/// Joins the call in [roomId], asking first when that would change the room.
///
/// Lives here rather than in a widget because the same action is now reachable
/// from more than one place, and the consent step below must not be something a
/// caller can forget to include.
Future<void> joinVoiceCall(
  BuildContext context,
  String roomId,
  VoiceJoinability joinability,
) async {
  // Not a WidgetRef: the dialogs below can outlive the widget that asked,
  // for example a profile card that closes as its Call button is pressed.
  final providers = ProviderScope.containerOf(context, listen: false);
  // Nor the asker's own context: the phone of a running call goes when that
  // call ends, which must not take the question or its outcome along.
  final host = Navigator.of(context, rootNavigator: true).context;

  // Reachable now that the icon is also shown for a call somebody else
  // started. Joining means writing our own call-membership state event, so
  // without the power to send it there is nothing to attempt — and letting the
  // join run anyway produced a failure that read like the call was broken
  // rather than like a permission we do not have.
  if (joinability == VoiceJoinability.forbidden) {
    await _explainForbidden(host);
    return;
  }

  // Its media key could not reach anybody, nor theirs us.
  if (isEncryptionDown(host, roomId, calling: true)) return;

  // Asked here as well: joining first leaves the call one is in, and what is
  // changed below goes by what the room is known to have.
  bool unknown() {
    if (!isRoomUnknown(providers.read(clientProvider), roomId)) return false;
    if (host.mounted) Notices.maybeOf(host)?.failed(l10n.syncNotReady);
    return true;
  }

  if (joinability == VoiceJoinability.needsEnabling) {
    bool live() => providers.read(joinableCallRunningProvider(roomId));
    final wasLive = live();
    final confirmed = await _confirmEnable(host);
    if (!confirmed) return;
    // Asked to join a call, not to start one, nor to change the room for it.
    if (wasLive && !live()) {
      if (host.mounted) Notices.maybeOf(host)?.info(l10n.callEnded);
      return;
    }

    // Explicitly, and before joining: nothing lowers this power level as a side
    // effect, and it is a permanent, room-wide, publicly visible change that
    // this app cannot undo.
    if (unknown()) return;
    final room = providers.read(clientProvider).getRoomById(roomId);
    if (room == null) return;
    try {
      await enableCallsForEveryone(room);
    } catch (error, stack) {
      debugPrint('[voice] enabling calls failed: $error\n$stack');
      return;
    }
  }

  // A chat still being made may not be known to be encrypted yet, and
  // the call would stay unencrypted.
  if (providers.read(heldBackRoomsProvider).contains(roomId)) {
    if (host.mounted) Notices.maybeOf(host)?.info(l10n.startingChat);
    return;
  }

  if (unknown()) return;

  await providers.read(callControllerProvider).join(roomId);
}

/// What a phone that joins (or starts) a call says about itself: the glyph is
/// the same whether joining is one click, needs the room's power levels
/// changed first, or is not open to us at all.
String joinCallTooltip(VoiceJoinability joinability, {required bool live}) =>
    switch (joinability) {
      VoiceJoinability.joinable =>
        live ? l10n.joinCallProgress : l10n.joinVoiceCall,
      VoiceJoinability.needsEnabling => l10n.enableCallsChannelThen,
      VoiceJoinability.forbidden => l10n.callRunningButOnly,
      VoiceJoinability.notJoined => l10n.joinRoomFirst,
    };

/// What a double click on [room] in a list does: joins the call running
/// there, when the setting for it is on.
///
/// Null without a running call, so that a stray double click never starts one.
VoidCallback? joinOnDoubleClick(
  BuildContext context,
  WidgetRef ref,
  RoomListItem room,
) {
  final enabled = ref.watch(
    voicePrefsProvider.select((prefs) => prefs.doubleClickToJoin),
  );
  if (!enabled || ref.watch(voiceParticipantsProvider(room.id)).isEmpty) {
    return null;
  }
  return () => joinVoiceCall(context, room.id, room.voiceJoinability);
}

Future<void> _explainForbidden(BuildContext context) async {
  final colors = context.colors;

  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.cannotJoinCall, style: context.text.title),
      content: Text(l10n.callRunningHereBut, style: context.text.messageBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close, style: TextStyle(color: colors.accent)),
        ),
      ],
    ),
  );
}

Future<bool> _confirmEnable(BuildContext context) async {
  final colors = context.colors;

  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.enableVoiceCalls, style: context.text.title),
      content: Text(l10n.voiceCallsNotEnabled, style: context.text.messageBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            l10n.enableJoin2,
            style: TextStyle(color: colors.voiceConnected),
          ),
        ),
      ],
    ),
  );

  return result ?? false;
}
