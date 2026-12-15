// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

import '../../../theme/theme_context.dart';
import '../../../theme/typography.dart';
import '../../../l10n/l10n.dart';

/// JSON as it is shown to people: two-space indent, keys as sent.
String prettyJson(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);

/// "View source" on a message: the event as this client holds it, and for an
/// encrypted message also the event as the server delivered it.
Future<void> showEventSource(BuildContext context, Event event) {
  final original = event.originalSource;
  return showSourceDialog(
    context,
    title: l10n.messageSource,
    subtitle: '${event.eventId} · ${event.roomId}',
    sections: [
      (
        label: original != null ? l10n.decryptedEvent : l10n.event,
        json: prettyJson(event.toJson()),
      ),
      if (original != null)
        (label: l10n.receivedEncrypted, json: prettyJson(original.toJson())),
    ],
  );
}

/// A dialog of one or more labelled JSON blocks, each selectable and with
/// its own copy button.
Future<void> showSourceDialog(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<({String label, String json})> sections,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    backgroundColor: context.colors.floatingSurface,
    title: Text(title, style: context.text.title),
    content: SizedBox(
      width: 640,
      height: 520,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (subtitle != null)
              SelectableText(subtitle, style: context.text.timestamp),
            for (final section in sections) ...[
              const SizedBox(height: 12),
              JsonBlock(label: section.label, json: section.json),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(l10n.close),
      ),
    ],
  ),
);

/// A labelled, selectable block of JSON with a copy button.
class JsonBlock extends StatelessWidget {
  const JsonBlock({super.key, required this.label, required this.json});

  final String label;
  final String json;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: context.text.subtitle.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.copy,
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.copy_outlined, color: colors.textMuted),
              onPressed: () => Clipboard.setData(ClipboardData(text: json)),
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.inputBackground,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: colors.divider),
          ),
          child: SelectableText(
            json,
            style: context.text.messageBody.copyWith(
              fontFamily: AppTypography.monoFamily,
              fontFamilyFallback: AppTypography.monoFamilyFallback,
              fontSize: context.text.sized(12),
              color: colors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
