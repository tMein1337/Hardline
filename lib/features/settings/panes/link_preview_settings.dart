// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../chat/link_previews/link_preview_prefs.dart';
import '../../chat/link_previews/site_groups.dart';
import '../widgets/settings_layout.dart';

/// Settings › Chat › Link previews, for the floating layouts.
class LinkPreviewSettings extends ConsumerStatefulWidget {
  const LinkPreviewSettings({super.key});

  @override
  ConsumerState<LinkPreviewSettings> createState() =>
      _LinkPreviewSettingsState();
}

class _LinkPreviewSettingsState extends ConsumerState<LinkPreviewSettings> {
  bool _sites = false;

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
              labelOf: (source) => source.label,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );

    return SettingsCard(
      child: Column(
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
            SettingsSwitchTile(
              key: const Key('link_previews_fallback'),
              value: prefs.fallback,
              title: 'Load it myself when the homeserver has none',
              contentPadding: EdgeInsets.zero,
              onChanged: (value) =>
                  controller.update((p) => p.copyWith(fallback: value)),
            ),
          const SizedBox(height: 4),
          Text(
            '• Via homeserver: your server sees the link\n'
            '• Load myself: the site sees your IP address\n'
            '• Loading yourself only works for sites the list below allows',
            style: context.text.subtitle,
          ),
          TextButton.icon(
            key: const Key('link_previews_sites'),
            style: TextButton.styleFrom(alignment: Alignment.centerLeft),
            onPressed: () => setState(() => _sites = !_sites),
            icon: Icon(
              _sites ? Icons.expand_less : Icons.expand_more,
              size: 18,
              color: colors.textMuted,
            ),
            label: Text(
              'Sites for self-loaded previews',
              style: context.text.subtitle.copyWith(color: colors.textMuted),
            ),
          ),
          if (_sites) ...[
            Text(
              'Higher groups win. Sites in a group and its subdomains.',
              style: context.text.subtitle,
            ),
            const SizedBox(height: 6),
            for (final (index, group) in prefs.groups.indexed)
              _GroupRow(
                group: group,
                first: index == 0,
                last: index == prefs.groups.length - 1,
                onToggle: (on) => controller.toggleGroup(group.id, on),
                onMove: (delta) => controller.moveGroup(group.id, delta),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                SizedBox(
                  width: 200,
                  child: Text(
                    'Sites in no active group',
                    style: context.text.messageBody,
                  ),
                ),
                Expanded(
                  child: SettingsChoice<bool>(
                    key: const Key('link_previews_unlisted'),
                    values: const [false, true],
                    selected: prefs.allowUnlisted,
                    labelOf: (allow) => allow ? 'Allow' : 'Block',
                    onChanged: (allow) => controller.update(
                      (p) => p.copyWith(allowUnlisted: allow),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.group,
    required this.first,
    required this.last,
    required this.onToggle,
    required this.onMove,
  });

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
            Switch(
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
