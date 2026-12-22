// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_info.dart';
import '../../../core/util/app_log.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../phone/phone_layout.dart';
import '../settings_screen.dart';
import '../widgets/settings_layout.dart';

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

/// What Copy puts on the clipboard: [summary] and the newest lines of [log].
/// GitHub refuses an issue over 65,536 characters, and the description needs
/// room as well. The saved file has every line.
///
/// In a code block, or GitHub would read `@user-1` as a mention, `#12` in a
/// stack trace as a link to an issue, and drop `<redacted>` as a tag.
@visibleForTesting
String logForClipboard(String summary, String log) {
  const maxLog = 50000;
  var lines = log;
  if (log.length > maxLog) {
    final tail = log.substring(log.length - maxLog);
    lines = '(older lines left out)\n${tail.substring(tail.indexOf('\n') + 1)}';
  }
  // Only a run of backticks at least as long as the fence can end the block.
  var fence = '```';
  while (lines.contains(fence)) {
    fence += '`';
  }
  return '$fence\n$summary\n\n$lines\n$fence\n';
}

class _BugReportDialog extends StatefulWidget {
  const _BugReportDialog();

  @override
  State<_BugReportDialog> createState() => _BugReportDialogState();
}

class _BugReportDialogState extends State<_BugReportDialog> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  bool _logSaved = false;

  /// What became of the log, in place of its hint.
  String? _logNote;
  bool _logFailed = false;

  /// Why the issue did not open.
  String? _openError;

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
      await writeChosenText(path, _log);
      if (mounted) {
        setState(() {
          _logSaved = true;
          _logFailed = false;
          _logNote = l10n.savedAttachIssue;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _logFailed = true;
          _logNote = l10n.couldNotSaveError(error);
        });
      }
    }
  }

  Future<void> _copyLog() async {
    await Clipboard.setData(
      ClipboardData(text: logForClipboard(systemSummary(), AppLog.text)),
    );
    if (mounted) {
      setState(() {
        _logFailed = false;
        _logNote = l10n.logCopied;
        // The link it speaks of is no longer on the clipboard.
        _openError = null;
      });
    }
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
      if (mounted) {
        setState(() {
          _openError = l10n.couldNotOpenBrowserLink;
          // The link has taken the log's place on the clipboard.
          if (_logNote == l10n.logCopied) _logNote = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final phone = isPhoneLayout(context);
    final cancel = TextButton(
      onPressed: () => Navigator.of(context).pop(),
      child: Text(l10n.cancel),
    );
    final open = FilledButton(
      key: const Key('bug_report_open_issue'),
      onPressed: _openIssue,
      child: Text(l10n.openIssueGitHub, textAlign: TextAlign.center),
    );
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: phone ? 16 : 40,
        vertical: 24,
      ),
      shape: context.shapes.rounded(22, BorderSide(color: colors.divider)),
      clipBehavior: Clip.antiAlias,
      child: FloatingSettingsTheme(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: phone
                ? const EdgeInsets.all(20)
                : const EdgeInsets.fromLTRB(28, 26, 28, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.reportProblem,
                  style: text.title.copyWith(
                    fontSize: text.sized(18),
                    fontWeight: FontWeight.w700,
                    color: colors.textHeader,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.issueOpensGitHubRead,
                  style: text.subtitle.copyWith(
                    fontSize: text.sized(13),
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 16),
                _Field(
                  fieldKey: const Key('bug_report_title'),
                  label: l10n.issueTitle,
                  hint: l10n.fewWords,
                  controller: _title,
                  autofocus: true,
                ),
                const SizedBox(height: 16),
                _Field(
                  fieldKey: const Key('bug_report_description'),
                  label: l10n.whatHappened,
                  hint: l10n.andWhatExpected,
                  controller: _description,
                  minLines: 4,
                  maxLines: 8,
                ),
                const SizedBox(height: 16),
                _LogRow(
                  note: _logNote,
                  failed: _logFailed,
                  onCopy: _copyLog,
                  onSave: _saveLog,
                ),
                if (_openError case final error?) ...[
                  const SizedBox(height: 12),
                  Text(
                    error,
                    style: text.subtitle.copyWith(color: colors.danger),
                  ),
                ],
                const SizedBox(height: 20),
                if (phone)
                  Row(
                    children: [
                      cancel,
                      const SizedBox(width: 8),
                      Expanded(child: open),
                    ],
                  )
                else
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 8,
                    overflowSpacing: 8,
                    children: [cancel, open],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A field with its label above, as on the sign-in card.
class _Field extends StatelessWidget {
  const _Field({
    required this.fieldKey,
    required this.label,
    required this.hint,
    required this.controller,
    this.autofocus = false,
    this.minLines,
    this.maxLines = 1,
  });

  final Key fieldKey;
  final String label;
  final String hint;
  final TextEditingController controller;
  final bool autofocus;
  final int? minLines;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: color, width: width),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: text.subtitle.copyWith(
            fontSize: text.sized(12.5),
            fontWeight: FontWeight.w600,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: fieldKey,
          controller: controller,
          autofocus: autofocus,
          minLines: minLines,
          maxLines: maxLines,
          textInputAction: maxLines == 1 ? TextInputAction.next : null,
          style: text.inputText,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: text.inputText.copyWith(color: colors.textMuted),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: isPhoneLayout(context) ? 13 : 9,
            ),
            border: border(colors.inputBorder),
            enabledBorder: border(colors.inputBorder),
            focusedBorder: border(colors.inputBorderFocused, 1.5),
          ),
        ),
      ],
    );
  }
}

/// The app log: what to know before sharing it, or what became of it, and
/// the two ways to take it along.
class _LogRow extends StatelessWidget {
  const _LogRow({
    required this.note,
    required this.failed,
    required this.onCopy,
    required this.onSave,
  });

  final String? note;
  final bool failed;
  final VoidCallback onCopy;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final small = text.subtitle.copyWith(
      fontSize: text.sized(12),
      color: colors.textMuted,
    );
    final color = failed ? colors.danger : colors.textHeader;
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            text: l10n.appLog,
            children: [TextSpan(text: '  ${l10n.optionalNote}', style: small)],
          ),
          style: text.messageBody.copyWith(color: colors.textHeader),
        ),
        const SizedBox(height: 2),
        if (note case final note?)
          Row(
            children: [
              Icon(
                failed ? Icons.error_outline : Icons.check,
                size: 14,
                color: color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(note, style: small.copyWith(color: color)),
              ),
            ],
          )
        else
          Text(l10n.readLogBeforeSharing, style: small),
      ],
    );
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        TextButton(
          key: const Key('bug_report_copy_log'),
          onPressed: onCopy,
          child: Text(l10n.copy),
        ),
        TextButton(
          key: const Key('bug_report_save_log'),
          onPressed: onSave,
          child: Text(l10n.saveToFile),
        ),
      ],
    );
    return SettingsAsideCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      // By the room there is, not by the phone layout: a chat window on the
      // desktop can be as narrow as a phone.
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < text.sized(340)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [about, const SizedBox(height: 10), buttons],
              )
            : Row(
                children: [
                  Expanded(child: about),
                  const SizedBox(width: 14),
                  buttons,
                ],
              ),
      ),
    );
  }
}
