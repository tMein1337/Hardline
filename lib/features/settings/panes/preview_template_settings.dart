// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/context_card.dart';
import '../../phone/phone_layout.dart';
import '../../../core/app_info.dart';
import '../../../core/util/open_link.dart';
import '../../../theme/theme_context.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../chat/link_previews/preview_template_prefs.dart';
import '../../chat/link_previews/preview_templates.dart';
import '../sync/settings_sync_ui.dart';
import '../sync/sync_items.dart';
import '../widgets/settings_layout.dart';
import '../../../l10n/l10n.dart';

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
          Text(l10n.oneFilePerKind, style: context.text.subtitle),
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
                  : () => unawaited(_delete(context, ref, template)),
            ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: const Key('preview_templates_import'),
                onPressed: () => _import(context, ref),
                icon: const Icon(Icons.file_open_outlined, size: 16),
                label: Text(l10n.importLabel),
              ),
              Tooltip(
                message: l10n.templateDocsTooltip,
                child: TextButton.icon(
                  key: const Key('preview_templates_docs'),
                  onPressed: () => openExternalUrl(
                    context,
                    Uri.parse(kPreviewTemplatesDocUrl),
                  ),
                  icon: const Icon(Icons.menu_book_outlined, size: 16),
                  label: Text(l10n.howToWriteTemplates),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    PreviewTemplate template,
  ) async {
    final controller = ref.read(previewTemplatesProvider.notifier);
    if (await confirmDeletedElsewhere(
      context,
      ref,
      SyncGroup.chat,
      template.name,
    )) {
      controller.remove(template.id);
    }
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: l10n.previewTemplate, extensions: ['json']),
        ],
      );
      if (file == null) return;
      if (await file.length() > kMaxTemplateBytes) {
        throw PreviewTemplateException(l10n.fileLargerThanKB);
      }
      final template = ref
          .read(previewTemplatesProvider.notifier)
          .import(await file.readAsString());
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.importedName(template.name))),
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
      await writeChosenText(path, template.source);
      messenger?.showSnackBar(SnackBar(content: Text(l10n.savedPath(path))));
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(_describe(error))));
    }
  }

  static String _describe(Object error) => switch (error) {
    PreviewTemplateException(:final message) => message,
    PathAccessException() => l10n.noPermissionWriteThere,
    FileSystemException() => l10n.couldNotReadWriteFile,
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

  /// The row's actions as a sheet, for a phone, whose rows have no room for
  /// them.
  void _menu(BuildContext anchor) {
    showContextCard<void>(
      anchor,
      builder: (menu) {
        CardAction action(
          String id,
          String label,
          IconData icon,
          VoidCallback onTap, {
          bool danger = false,
        }) => CardAction(
          key: Key('preview_template_${id}_${template.id}'),
          label: label,
          icon: icon,
          danger: danger,
          onTap: onTap,
        );
        return ContextMenuCard(
          actions: [
            if (!first)
              action('up', l10n.moveUp, Icons.arrow_upward, () => onMove(-1)),
            if (!last)
              action(
                'down',
                l10n.moveDown,
                Icons.arrow_downward,
                () => onMove(1),
              ),
            action(
              'duplicate',
              l10n.duplicate,
              Icons.copy_all_outlined,
              onDuplicate,
            ),
            action('export', l10n.exportLabel, Icons.save_alt, onExport),
            if (onDelete case final delete?)
              action(
                'delete',
                l10n.delete,
                Icons.delete_outline,
                delete,
                danger: true,
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final phone = isPhoneLayout(context);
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
        height: phone ? 56 : 44,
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
                          message: l10n.anotherImportedTemplateMatches,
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
                              l10n.conflict,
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
            if (phone)
              Builder(
                builder: (anchor) => IconButton(
                  key: Key('preview_template_more_${template.id}'),
                  tooltip: l10n.more,
                  iconSize: 20,
                  onPressed: () => _menu(anchor),
                  icon: const Icon(Icons.more_horiz),
                ),
              )
            else ...[
              action(
                l10n.moveUp,
                Icons.arrow_upward,
                first ? null : () => onMove(-1),
              ),
              action(
                l10n.moveDown,
                Icons.arrow_downward,
                last ? null : () => onMove(1),
              ),
              action(
                l10n.duplicate,
                Icons.copy_all_outlined,
                onDuplicate,
                Key('preview_template_duplicate_${template.id}'),
              ),
              action(l10n.exportLabel, Icons.save_alt, onExport),
              if (onDelete != null)
                action(
                  l10n.delete,
                  Icons.delete_outline,
                  onDelete,
                  Key('preview_template_delete_${template.id}'),
                ),
            ],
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
