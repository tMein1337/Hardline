// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../settings/widgets/text_prompt.dart';

/// What a report is about.
enum ReportTarget { message, room, person }

/// Asks for a reason and reports to the homeserver's administrators — not
/// to the room's moderators, which is what the description says, so nobody
/// expects the room to hear of it.
///
/// [eventId] for a message, [userId] for a person; a room needs neither.
Future<void> reportContent(
  BuildContext context, {
  required Client client,
  required ReportTarget target,
  required String roomId,
  String? eventId,
  String? userId,
}) async {
  final noun = switch (target) {
    ReportTarget.message => 'message',
    ReportTarget.room => 'room',
    ReportTarget.person => 'person',
  };
  final reason = await promptForText(
    context,
    title: 'Report this $noun',
    description:
        'The report goes to the administrators of your homeserver, not to '
        'the room. They see the $noun and your reason.',
    hint: 'Why? (optional for a message)',
    confirmLabel: 'Report',
  );
  if (reason == null || !context.mounted) return;
  if (reason.isEmpty && target != ReportTarget.message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('A report needs a reason.')));
    return;
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    switch (target) {
      case ReportTarget.message:
        await client.reportEvent(
          roomId,
          eventId!,
          reason: reason.isEmpty ? null : reason,
        );
      case ReportTarget.room:
        await client.reportRoom(roomId, reason);
      case ReportTarget.person:
        await client.reportUser(userId!, reason);
    }
    messenger?.showSnackBar(const SnackBar(content: Text('Reported.')));
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text('Could not report: $error')),
    );
  }
}
