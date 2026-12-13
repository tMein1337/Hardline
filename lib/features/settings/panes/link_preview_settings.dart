// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../chat/link_previews/link_preview_prefs.dart';
import '../../common/context_card.dart';
import '../../chat/link_previews/site_groups.dart';
import '../widgets/settings_layout.dart';

/// Settings › Chat › Link previews, for the floating layouts.
class LinkPreviewSettings extends ConsumerStatefulWidget {
  const LinkPreviewSettings({super.key, this.sites = false});

  /// The site groups for self-loaded previews instead of the sources: the
  /// design keeps them behind Chat's "more" row.
  final bool sites;

  @override
  ConsumerState<LinkPreviewSettings> createState() =>
      _LinkPreviewSettingsState();
}

class _LinkPreviewSettingsState extends ConsumerState<LinkPreviewSettings> {
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(linkPreviewPrefsProvider);
    final controller = ref.read(linkPreviewPrefsProvider.notifier);
    final colors = context.colors;
    final usesServer =
        prefs.normalRooms == PreviewSource.homeserver ||
        prefs.encryptedRooms == PreviewSource.homeserver;

    Widget source(
      String label,
      PreviewSource value,
      Key key,
      ValueChanged<PreviewSource> onChanged,
    ) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: context.text.messageBody),
          ),
          Expanded(
            child: SettingsChoice<PreviewSource>(
              key: key,
              values: PreviewSource.values,
              selected: value,
              accent: true,
              labelOf: (source) => source.label,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );

    if (widget.sites) return _sitesList(context, prefs, controller);

    final note = context.text.timestamp.copyWith(
      color: colors.textMuted,
      height: 1.6,
    );
    TextSpan bold(String lead, String rest) => TextSpan(
      children: [
        TextSpan(
          text: lead,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
        TextSpan(text: rest),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        source(
          'Normal rooms',
          prefs.normalRooms,
          const Key('link_previews_normal'),
          (value) => controller.update((p) => p.copyWith(normalRooms: value)),
        ),
        source(
          'Encrypted rooms',
          prefs.encryptedRooms,
          const Key('link_previews_encrypted'),
          (value) =>
              controller.update((p) => p.copyWith(encryptedRooms: value)),
        ),
        if (usesServer)
          SettingsToggleRow(
            key: const Key('link_previews_fallback'),
            value: prefs.fallback,
            title: 'Load myself if the server has none',
            inline: 'Off by default',
            onChanged: (value) =>
                controller.update((p) => p.copyWith(fallback: value)),
          ),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(
            children: [
              bold('Via homeserver: ', 'your server sees the URL.\n'),
              bold('Load myself: ', 'the website sees your IP.\n'),
              bold('Off: ', 'nobody sees anything.'),
            ],
          ),
          style: note,
        ),
        const SizedBox(height: 4),
        Text(
          'Messages stay encrypted either way. Only the link is looked up, '
          'and only by readers who have previews on. Loading yourself only '
          'works for the sites allowed under More.',
          style: note,
        ),
      ],
    );
  }

  Widget _sitesList(
    BuildContext context,
    LinkPreviewPrefs prefs,
    LinkPreviewPrefsController controller,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Sites for self-loaded previews. Higher groups win; a site counts '
          'with its subdomains.',
          style: context.text.timestamp.copyWith(
            color: context.colors.textMuted,
          ),
        ),
        const SizedBox(height: 6),
        for (final (index, group) in prefs.groups.indexed)
          _GroupRow(
            group: group,
            first: index == 0,
            last: index == prefs.groups.length - 1,
            onToggle: (on) => controller.toggleGroup(group.id, on),
            onMove: (delta) => controller.moveGroup(group.id, delta),
            onMore: (anchor) => _groupMenu(anchor, group),
          ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                'Sites in no active group',
                style: context.text.messageBody,
              ),
            ),
            SettingsChoice<bool>(
              key: const Key('link_previews_unlisted'),
              values: const [false, true],
              selected: prefs.allowUnlisted,
              compact: true,
              labelOf: (allow) => allow ? 'Allow' : 'Block',
              onChanged: (allow) =>
                  controller.update((p) => p.copyWith(allowUnlisted: allow)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('site_groups_import'),
            onPressed: _import,
            child: const Text('Import group…'),
          ),
        ),
      ],
    );
  }

  void _groupMenu(BuildContext anchor, SiteGroup group) {
    final controller = ref.read(linkPreviewPrefsProvider.notifier);
    showContextCard<void>(
      anchor,
      builder: (menu) => ContextMenuCard(
        actions: [
          CardAction(
            key: Key('site_group_export_${group.id}'),
            label: 'Export…',
            icon: Icons.save_alt,
            onTap: () {
              Navigator.of(menu).pop();
              _export(group);
            },
          ),
          if (!group.builtIn)
            CardAction(
              key: Key('site_group_remove_${group.id}'),
              label: 'Remove',
              icon: Icons.delete_outline,
              danger: true,
              onTap: () {
                Navigator.of(menu).pop();
                controller.removeGroup(group.id);
              },
            ),
        ],
      ),
    );
  }

  Future<void> _import() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Site group', extensions: ['json']),
        ],
      );
      if (file == null) return;
      if (await file.length() > kMaxSiteGroupBytes) {
        throw const SiteGroupFileException(
          'That file is larger than 256 KB, too large for a group.',
        );
      }
      final group = ref
          .read(linkPreviewPrefsProvider.notifier)
          .importGroup(await file.readAsString());
      messenger?.showSnackBar(
        SnackBar(content: Text('Imported “${group.name}” at the top')),
      );
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(_describe(error))));
    }
  }

  Future<void> _export(SiteGroup group) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final stem = group.name
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-|-$'), '');
      final path = await chooseSaveLocation(
        suggestedName: '${stem.isEmpty ? 'sites' : stem}$kSiteGroupExtension',
      );
      if (path == null) return;
      await File(path).writeAsString(siteGroupFile(group), flush: true);
      messenger?.showSnackBar(SnackBar(content: Text('Saved to $path')));
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(_describe(error))));
    }
  }

  static String _describe(Object error) => switch (error) {
    SiteGroupFileException(:final message) => message,
    PathAccessException() =>
      'No permission to write there. Pick another folder.',
    FileSystemException() => 'Could not read or write that file.',
    _ => '$error',
  };
}

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.group,
    required this.first,
    required this.last,
    required this.onToggle,
    required this.onMove,
    required this.onMore,
  });

  final void Function(BuildContext anchor) onMore;
  final SiteGroup group;
  final bool first;
  final bool last;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onMove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tagColor = switch (group.kind) {
      SiteGroupKind.allow => colors.success,
      SiteGroupKind.block => colors.danger,
      SiteGroupKind.mixed => colors.warning,
    };
    return Opacity(
      opacity: group.enabled ? 1 : 0.55,
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      group.name,
                      style: context.text.messageBody,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: ShapeDecoration(
                      color: tagColor.withValues(alpha: 0.18),
                      shape: context.shapes.rounded(6),
                    ),
                    child: Text(
                      group.kind.label,
                      style: context.text.timestamp.copyWith(
                        color: tagColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${group.size} sites', style: context.text.timestamp),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Move up',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: first ? null : () => onMove(-1),
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              tooltip: 'Move down',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: last ? null : () => onMove(1),
              icon: const Icon(Icons.arrow_downward),
            ),
            Builder(
              builder: (anchor) => IconButton(
                key: Key('site_group_more_${group.id}'),
                tooltip: 'More',
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                onPressed: () => onMore(anchor),
                icon: const Icon(Icons.more_horiz),
              ),
            ),
            const SizedBox(width: 6),
            CompactSwitch(
              key: Key('site_group_${group.id}'),
              value: group.enabled,
              onChanged: onToggle,
            ),
          ],
        ),
      ),
    );
  }
}
