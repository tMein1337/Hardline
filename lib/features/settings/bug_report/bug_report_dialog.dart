// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_info.dart';
import '../../../core/util/app_log.dart';
import '../../../theme/theme_context.dart';
import '../../chat/attachments/attachment_picker_source.dart';

/// "Report a problem": what happened, the version and system, and the app's
/// recent log, turned into a GitHub issue.
///
/// Hardline has no server to send reports to, so nothing is sent from here.
/// The issue opens in the browser for the person to read and submit, and
/// the log is saved to a file they attach themselves, after looking at it.
Future<void> showBugReport(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _BugReportDialog(),
);

/// The facts every report needs.
String systemSummary() => [
  'Hardline $kVersionLine',
  if (!kIsWeb) '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
  if (!kIsWeb) 'Dart ${Platform.version.split(' ').first}',
].join('\n');

/// The GitHub "new issue" page with [title] and [body] filled in.
@visibleForTesting
Uri issueUri({required String title, required String body}) {
  // Browsers and GitHub refuse very long addresses; the log never goes in.
  const maxBody = 6000;
  final trimmed = body.length > maxBody
      ? '${body.substring(0, maxBody)}\n…'
      : body;
  return Uri.parse(
    '$kIssuesUrl/new',
  ).replace(queryParameters: {'title': title, 'body': trimmed});
}

@visibleForTesting
String issueBody({required String description, required bool logSaved}) =>
    '### What happened\n\n'
    '${description.trim().isEmpty ? '_Please describe it._' : description.trim()}'
    '\n\n### System\n\n```\n${systemSummary()}\n```\n'
    '${logSaved ? '\n### Log\n\n_Attach the saved log file here, after '
              'reading it through._\n' : ''}';

class _BugReportDialog extends StatefulWidget {
  const _BugReportDialog();

  @override
  State<_BugReportDialog> createState() => _BugReportDialogState();
}

class _BugReportDialogState extends State<_BugReportDialog> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  bool _logSaved = false;
  String? _note;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  String get _log => '${systemSummary()}\n\n${AppLog.text}\n';

  Future<void> _saveLog() async {
    final stamp = DateTime.now()
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(':', '-');
    final path = await chooseSaveLocation(
      suggestedName: 'hardline-log-$stamp.txt',
    );
    if (path == null) return;
    try {
      await File(path).writeAsString(_log, flush: true);
      if (mounted) {
        setState(() {
          _logSaved = true;
          _note = 'Saved. Attach it to the issue.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _note = 'Could not save: $error');
    }
  }

  Future<void> _copyLog() async {
    await Clipboard.setData(ClipboardData(text: _log));
    if (mounted) setState(() => _note = 'Log copied.');
  }

  Future<void> _openIssue() async {
    final title = _title.text.trim();
    final uri = issueUri(
      title: title.isEmpty ? 'Problem report' : title,
      body: issueBody(description: _description.text, logSaved: _logSaved),
    );
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!mounted) return;
    if (opened) {
      Navigator.of(context).pop();
    } else {
      await Clipboard.setData(ClipboardData(text: uri.toString()));
      setState(() => _note = 'Could not open a browser. The link is copied.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.text.timestamp;
    final lines = AppLog.text.isEmpty
        ? 0
        : '\n'.allMatches(AppLog.text).length + 1;
    return AlertDialog(
      title: const Text('Report a problem'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('bug_report_title'),
              controller: _title,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'In a few words'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('bug_report_description'),
              controller: _description,
              minLines: 4,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'What happened, and what you expected',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'The issue opens on GitHub for you to read and send. It is '
              'public. Hardline sends nothing by itself.',
              style: muted,
            ),
            const SizedBox(height: 8),
            Text(
              'The app log ($lines lines, kept only in memory since the start) '
              'can help. Tokens and passwords are taken out, but room names, '
              'user IDs and server addresses stay in, so read it before you '
              'attach it.',
              style: muted,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('bug_report_save_log'),
                  onPressed: _saveLog,
                  icon: const Icon(Icons.save_alt, size: 16),
                  label: const Text('Save log…'),
                ),
                TextButton.icon(
                  onPressed: _copyLog,
                  icon: const Icon(Icons.copy_all_outlined, size: 16),
                  label: const Text('Copy log'),
                ),
              ],
            ),
            if (_note case final note?) ...[
              const SizedBox(height: 6),
              Text(note, style: muted.copyWith(color: context.colors.accent)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('bug_report_open_issue'),
          onPressed: _openIssue,
          child: const Text('Open the issue on GitHub'),
        ),
      ],
    );
  }
}
