// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../settings/widgets/text_prompt.dart';
import '../../l10n/l10n.dart';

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
  final reason = await promptForText(
    context,
    title: l10n.reportThis(target.name),
    description: l10n.reportGoesToAdmins(target.name),
    hint: l10n.whyOptionalMessage,
    confirmLabel: l10n.report,
  );
  if (reason == null || !context.mounted) return;
  if (reason.isEmpty && target != ReportTarget.message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(l10n.reportNeedsReason)));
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
    messenger?.showSnackBar(SnackBar(content: Text(l10n.reported)));
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.couldNotReportError(error))),
    );
  }
}
