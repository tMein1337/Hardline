// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import 'call_controller_provider.dart';
import 'voice_joinability.dart';
import '../../l10n/l10n.dart';
import 'calls_available.dart';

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
  // Every control that leads here is hidden where calls are missing; this
  // keeps a stray path (a shortcut, an imported setting) from trying anyway.
  if (!callsAvailable) return;
  final providers = ProviderScope.containerOf(context, listen: false);

  // Reachable now that the icon is also shown for a call somebody else
  // started. Joining means writing our own call-membership state event, so
  // without the power to send it there is nothing to attempt — and letting the
  // join run anyway produced a failure that read like the call was broken
  // rather than like a permission we do not have.
  if (joinability == VoiceJoinability.forbidden) {
    await _explainForbidden(context);
    return;
  }

  if (joinability == VoiceJoinability.needsEnabling) {
    final confirmed = await _confirmEnable(context);
    if (!confirmed || !context.mounted) return;

    // Explicitly, and before joining: nothing lowers this power level as a side
    // effect, and it is a permanent, room-wide, publicly visible change that
    // this app cannot undo.
    final room = providers.read(clientProvider).getRoomById(roomId);
    if (room == null) return;
    try {
      await enableCallsForEveryone(room);
    } catch (error, stack) {
      debugPrint('[voice] enabling calls failed: $error\n$stack');
      return;
    }
  }

  await providers.read(callControllerProvider).join(roomId);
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
