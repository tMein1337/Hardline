// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_info.dart';
import '../../../core/util/open_link.dart';
import '../../../theme/theme_context.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../chat/link_previews/preview_template_prefs.dart';
import '../../chat/link_previews/preview_templates.dart';
import '../widgets/settings_layout.dart';

/// Settings › Chat › Preview templates: import, export, order and switch
/// `.hlpreview.json` files. There is no editor in the app; a template is
/// written in any text editor.
class PreviewTemplateSettings extends ConsumerWidget {
  const PreviewTemplateSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final templates = ref.watch(previewTemplatesProvider);
    final controller = ref.read(previewTemplatesProvider.notifier);
    final conflicts = templates.conflicts;

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '• One file per kind of page, written in any editor\n'
            '• More exact matches win; imported beats built-in',
            style: context.text.subtitle,
          ),
          const SizedBox(height: 6),
          for (final (index, template) in templates.all.indexed)
            _TemplateRow(
              template: template,
              enabled: templates.isEnabled(template.id),
              conflict: conflicts.contains(template.id),
              first: index == 0,
              last: index == templates.all.length - 1,
              onToggle: (on) => controller.setEnabled(template.id, on),
              onMove: (delta) => controller.move(template.id, delta),
              onDuplicate: () => controller.duplicate(template.id),
              onExport: () => _export(context, template),
              onDelete: template.builtIn
                  ? null
                  : () => controller.remove(template.id),
            ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: const Key('preview_templates_import'),
                onPressed: () => _import(context, ref),
                icon: const Icon(Icons.file_open_outlined, size: 16),
                label: const Text('Import…'),
              ),
              Tooltip(
                message:
                    'The file format, examples and how to share '
                    'templates, on GitHub',
                child: TextButton.icon(
                  key: const Key('preview_templates_docs'),
                  onPressed: () => openExternalUrl(
                    context,
                    Uri.parse(kPreviewTemplatesDocUrl),
                  ),
                  icon: const Icon(Icons.menu_book_outlined, size: 16),
                  label: const Text('How to write templates'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Preview template', extensions: ['json']),
        ],
      );
      if (file == null) return;
      if (await file.length() > kMaxTemplateBytes) {
        throw const PreviewTemplateException(
          'That file is larger than 64 KB, too large for a template.',
        );
      }
      final template = ref
          .read(previewTemplatesProvider.notifier)
          .import(await file.readAsString());
      messenger?.showSnackBar(
        SnackBar(content: Text('Imported “${template.name}”')),
      );
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(_describe(error))));
    }
  }

  Future<void> _export(BuildContext context, PreviewTemplate template) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final stem = template.name
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-|-$'), '');
      final path = await chooseSaveLocation(
        suggestedName:
            '${stem.isEmpty ? 'template' : stem}$kPreviewTemplateExtension',
      );
      if (path == null) return;
      await File(path).writeAsString(template.source, flush: true);
      messenger?.showSnackBar(SnackBar(content: Text('Saved to $path')));
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(_describe(error))));
    }
  }

  static String _describe(Object error) => switch (error) {
    PreviewTemplateException(:final message) => message,
    PathAccessException() =>
      'No permission to write there. Pick another folder.',
    FileSystemException() => 'Could not read or write that file.',
    _ => '$error',
  };
}

class _TemplateRow extends StatelessWidget {
  const _TemplateRow({
    required this.template,
    required this.enabled,
    required this.conflict,
    required this.first,
    required this.last,
    required this.onToggle,
    required this.onMove,
    required this.onDuplicate,
    required this.onExport,
    required this.onDelete,
  });

  final PreviewTemplate template;
  final bool enabled;
  final bool conflict;
  final bool first;
  final bool last;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onMove;
  final VoidCallback onDuplicate;
  final VoidCallback onExport;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    IconButton action(
      String tip,
      IconData icon,
      VoidCallback? onPressed, [
      Key? key,
    ]) => IconButton(
      key: key,
      tooltip: tip,
      iconSize: 16,
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
      icon: Icon(icon),
    );

    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          template.name,
                          style: context.text.messageBody,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (conflict) ...[
                        const SizedBox(width: 8),
                        Tooltip(
                          message:
                              'Another imported template matches the same '
                              'links. The higher one is used.',
                          child: Container(
                            key: Key(
                              'preview_template_conflict_${template.id}',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: ShapeDecoration(
                              color: colors.warning.withValues(alpha: 0.18),
                              shape: context.shapes.rounded(6),
                            ),
                            child: Text(
                              'Conflict',
                              style: context.text.timestamp.copyWith(
                                color: colors.warning,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    '${template.builtIn ? 'built-in' : 'imported'}'
                    ' · ${template.domains.join(', ')}',
                    style: context.text.timestamp,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            action(
              'Move up',
              Icons.arrow_upward,
              first ? null : () => onMove(-1),
            ),
            action(
              'Move down',
              Icons.arrow_downward,
              last ? null : () => onMove(1),
            ),
            action(
              'Duplicate',
              Icons.copy_all_outlined,
              onDuplicate,
              Key('preview_template_duplicate_${template.id}'),
            ),
            action('Export…', Icons.save_alt, onExport),
            if (onDelete != null)
              action(
                'Delete',
                Icons.delete_outline,
                onDelete,
                Key('preview_template_delete_${template.id}'),
              ),
            const SizedBox(width: 6),
            CompactSwitch(
              key: Key('preview_template_${template.id}'),
              value: enabled,
              onChanged: onToggle,
            ),
          ],
        ),
      ),
    );
  }
}
