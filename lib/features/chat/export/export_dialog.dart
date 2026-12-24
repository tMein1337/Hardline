// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/group_chats.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../notifications/push_routes.dart';
import '../../settings/widgets/settings_layout.dart';
import '../attachments/attachment_picker_source.dart';
import '../attachments/safe_filename.dart';
import 'chat_export.dart';
import '../../../l10n/l10n.dart';
import '../../common/notice.dart';

/// Export chat…: format and range, then where to save it.
Future<void> showExportChat(BuildContext context, Room room) =>
    showDialog<void>(
      context: context,
      builder: (_) => _ExportDialog(room: room),
    );

class _ExportDialog extends StatefulWidget {
  const _ExportDialog({required this.room});

  final Room room;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  ExportFormat _format = ExportFormat.html;
  ExportRange _range = ExportRange.last1000;
  bool _busy = false;
  int _loaded = 0;
  String? _error;

  Future<void> _export() async {
    final name = displaySafeName(widget.room.shownName());
    final path = await chooseSaveLocation(
      suggestedName: safeFilename('$name.${_format.extension}'),
    );
    if (path == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final events = await collectForExport(
        widget.room,
        _range,
        onProgress: (count) {
          if (mounted) setState(() => _loaded = count);
        },
      );
      await saveExport(
        path,
        writeExport(
          _format,
          roomName: name,
          roomId: widget.room.id,
          events: events,
        ),
      );
      if (!mounted) return;
      final notices = Notices.maybeOf(context);
      Navigator.of(context).pop();
      notices?.done(l10n.exportedEventsCountEntries(events.length));
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.exportChat, style: context.text.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            UnsavedInput(unsaved: () => _busy, child: const SizedBox.shrink()),
            Text(l10n.format, style: context.text.fieldLabel),
            const SizedBox(height: 6),
            SettingsChoice<ExportFormat>(
              values: ExportFormat.values,
              selected: _format,
              labelOf: (format) => format.label,
              onChanged: _busy
                  ? (_) {}
                  : (format) => setState(() => _format = format),
            ),
            const SizedBox(height: 14),
            Text(l10n.howFARBACK, style: context.text.fieldLabel),
            const SizedBox(height: 6),
            for (final range in ExportRange.values)
              RadioListTile<ExportRange>(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: range,
                // ignore: deprecated_member_use
                groupValue: _range,
                // ignore: deprecated_member_use
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _range = value ?? _range),
                title: Text(range.label),
              ),
            const SizedBox(height: 6),
            Text(
              widget.room.encrypted
                  ? l10n.fileHoldsDecryptedMessages
                  : l10n.filesPicturesNotIncluded,
              style: context.text.timestamp,
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
              const SizedBox(height: 4),
              Text(
                l10n.loadedEventsRead(_loaded),
                style: context.text.timestamp,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: colors.danger)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: const Key('export_chat_save'),
          onPressed: _busy ? null : _export,
          child: Text(l10n.exportLabel),
        ),
      ],
    );
  }
}
