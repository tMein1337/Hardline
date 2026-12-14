// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../message_deletion.dart';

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
              ? 'The homeserver did not let you delete that message.'
              : 'Could not delete the message: $text',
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
        someoneElses ? 'Remove message?' : 'Delete message?',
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
                  ? 'Removes $sender\'s message for everybody in this room. '
                        'Everybody sees that you removed it.'
                  : 'Removes it for everybody in this room, along with its '
                        'earlier versions if you edited it.',
              style: context.text.messageBody,
            ),
            const SizedBox(height: 8),
            Text(
              'Anybody who has already read it, or got a notification for '
              'it, may still have a copy.',
              style: context.text.subtitle,
            ),
            if (someoneElses) ...[
              const SizedBox(height: 14),
              TextField(
                key: const Key('delete_message_reason'),
                controller: _reason,
                autofocus: true,
                style: context.text.messageBody,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Reason (optional, everybody sees it)',
                ),
                onSubmitted: (_) => _confirm(),
              ),
            ],
            if (!someoneElses) ...[
              const SizedBox(height: 8),
              Text(
                'Tip: hold Shift while clicking Delete to skip this question.',
                style: context.text.timestamp,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        TextButton(
          key: const Key('delete_message_confirm'),
          onPressed: _confirm,
          child: Text(
            someoneElses ? 'Remove' : 'Delete',
            style: TextStyle(color: colors.danger),
          ),
        ),
      ],
    );
  }
}
