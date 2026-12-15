// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../message_deletion.dart';
import '../../../l10n/l10n.dart';

/// The hover bar's Delete: asks, then deletes [original] for everybody.
///
/// Holding Shift while clicking skips the question for one's own messages,
/// for clearing up several in a row. Not for somebody else's: removing
/// those is a moderator's act that everybody sees, and gets asked every
/// time. A message that never reached the server is dropped without asking,
/// since nobody but us ever saw it.
Future<void> deleteMessageFromBar(BuildContext context, Event original) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final String? reason;
  if (!original.status.isSent) {
    reason = null;
  } else if (!deletesSomeoneElses(original) &&
      HardwareKeyboard.instance.isShiftPressed) {
    reason = null;
  } else {
    final answer = await showDialog<_Answer>(
      context: context,
      builder: (_) => _ConfirmDelete(original: original),
    );
    if (answer == null) return;
    reason = answer.reason;
  }

  try {
    await deleteMessage(original, reason: reason);
  } catch (error) {
    debugPrint('Could not delete ${original.eventId}: $error');
    final text = error.toString();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          text.contains('M_FORBIDDEN')
              ? l10n.homeserverDidNotLet
              : l10n.couldNotDeleteMessage(text),
        ),
      ),
    );
  }
}

/// What the question came back with. A class rather than the bare reason so
/// that "Delete without a reason" and "Cancel" are not both null.
class _Answer {
  const _Answer(this.reason);

  final String? reason;
}

class _ConfirmDelete extends StatefulWidget {
  const _ConfirmDelete({required this.original});

  final Event original;

  @override
  State<_ConfirmDelete> createState() => _ConfirmDeleteState();
}

class _ConfirmDeleteState extends State<_ConfirmDelete> {
  // Lives in the State, not beside showDialog: the dialog's future completes
  // while the field is still on screen for the closing animation.
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _confirm() {
    final reason = _reason.text.trim();
    Navigator.of(context).pop(_Answer(reason.isEmpty ? null : reason));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final original = widget.original;
    final someoneElses = deletesSomeoneElses(original);
    final sender = displaySafeName(
      original.senderFromMemoryOrFallback.calcDisplayname(),
    );

    return AlertDialog(
      key: const Key('delete_message_dialog'),
      backgroundColor: colors.floatingSurface,
      title: Text(
        someoneElses ? l10n.removeMessage : l10n.deleteMessage,
        style: context.text.title,
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              someoneElses
                  ? l10n.removesSenderSMessage(sender)
                  : l10n.removesEverybodyRoomAlong,
              style: context.text.messageBody,
            ),
            const SizedBox(height: 8),
            Text(l10n.anybodyWhoHasAlready, style: context.text.subtitle),
            if (someoneElses) ...[
              const SizedBox(height: 14),
              TextField(
                key: const Key('delete_message_reason'),
                controller: _reason,
                autofocus: true,
                style: context.text.messageBody,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: l10n.reasonOptionalEverybodySees,
                ),
                onSubmitted: (_) => _confirm(),
              ),
            ],
            if (!someoneElses) ...[
              const SizedBox(height: 8),
              Text(l10n.tipHoldShiftWhile, style: context.text.timestamp),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        TextButton(
          key: const Key('delete_message_confirm'),
          onPressed: _confirm,
          child: Text(
            someoneElses ? l10n.remove : l10n.delete,
            style: TextStyle(color: colors.danger),
          ),
        ),
      ],
    );
  }
}
