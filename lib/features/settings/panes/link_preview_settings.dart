// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../phone/phone_layout.dart';
import '../../../theme/theme_context.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../chat/link_previews/link_preview_prefs.dart';
import '../../common/context_card.dart';
import '../../chat/link_previews/site_groups.dart';
import '../sync/settings_sync_ui.dart';
import '../sync/sync_items.dart';
import '../widgets/settings_layout.dart';
import '../../../l10n/l10n.dart';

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
      child: SettingsLabeledRow(
        label: label,
        labelWidth: 150,
        child: SettingsChoice<PreviewSource>(
          key: key,
          values: PreviewSource.values,
          selected: value,
          accent: true,
          labelOf: (source) => source.label,
          onChanged: onChanged,
        ),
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
          l10n.normalRooms,
          prefs.normalRooms,
          const Key('link_previews_normal'),
          (value) => controller.update((p) => p.copyWith(normalRooms: value)),
        ),
        source(
          l10n.encryptedRooms,
          prefs.encryptedRooms,
          const Key('link_previews_encrypted'),
          (value) =>
              controller.update((p) => p.copyWith(encryptedRooms: value)),
        ),
        if (usesServer)
          SettingsToggleRow(
            key: const Key('link_previews_fallback'),
            value: prefs.fallback,
            title: l10n.loadMyselfIfServer,
            inline: l10n.offDefault,
            onChanged: (value) =>
                controller.update((p) => p.copyWith(fallback: value)),
          ),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(
            children: [
              bold(l10n.viaHomeserver2, l10n.serverSeesURL),
              bold(l10n.loadMyself2, l10n.websiteSeesIP),
              bold(l10n.offColon, l10n.nobodySeesAnything),
            ],
          ),
          style: note,
        ),
        const SizedBox(height: 4),
        Text(l10n.messagesStayEncryptedEither, style: note),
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
          l10n.sitesSelfLoadedPreviewsHigher,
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
            onMore: (anchor) => _groupMenu(
              anchor,
              group,
              first: index == 0,
              last: index == prefs.groups.length - 1,
            ),
          ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.sitesNoActiveGroup,
                style: context.text.messageBody,
              ),
            ),
            SettingsChoice<bool>(
              key: const Key('link_previews_unlisted'),
              values: const [false, true],
              selected: prefs.allowUnlisted,
              compact: true,
              labelOf: (allow) => allow ? l10n.allow : l10n.block,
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
            child: Text(l10n.importGroup),
          ),
        ),
      ],
    );
  }

  void _groupMenu(
    BuildContext anchor,
    SiteGroup group, {
    required bool first,
    required bool last,
  }) {
    final controller = ref.read(linkPreviewPrefsProvider.notifier);
    showContextCard<void>(
      anchor,
      builder: (_) => ContextMenuCard(
        actions: [
          // On a phone the row has no room for these.
          if (isPhoneLayout(context)) ...[
            if (!first)
              CardAction(
                key: Key('site_group_up_${group.id}'),
                label: l10n.moveUp,
                icon: Icons.arrow_upward,
                onTap: () => controller.moveGroup(group.id, -1),
              ),
            if (!last)
              CardAction(
                key: Key('site_group_down_${group.id}'),
                label: l10n.moveDown,
                icon: Icons.arrow_downward,
                onTap: () => controller.moveGroup(group.id, 1),
              ),
          ],
          CardAction(
            key: Key('site_group_export_${group.id}'),
            label: l10n.exportLabel,
            icon: Icons.save_alt,
            onTap: () => _export(group),
          ),
          if (!group.builtIn)
            CardAction(
              key: Key('site_group_remove_${group.id}'),
              label: l10n.remove,
              icon: Icons.delete_outline,
              danger: true,
              onTap: () => unawaited(_remove(group)),
            ),
        ],
      ),
    );
  }

  Future<void> _remove(SiteGroup group) async {
    final controller = ref.read(linkPreviewPrefsProvider.notifier);
    if (await confirmDeletedElsewhere(
      context,
      ref,
      SyncGroup.privacy,
      group.name,
    )) {
      controller.removeGroup(group.id);
    }
  }

  Future<void> _import() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: l10n.siteGroup, extensions: ['json']),
        ],
      );
      if (file == null) return;
      if (await file.length() > kMaxSiteGroupBytes) {
        throw SiteGroupFileException(l10n.fileLargerThanKBToo);
      }
      final group = ref
          .read(linkPreviewPrefsProvider.notifier)
          .importGroup(await file.readAsString());
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.importedNameTop(group.label))),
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
      await writeChosenText(path, siteGroupFile(group));
      messenger?.showSnackBar(SnackBar(content: Text(l10n.savedPath(path))));
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(_describe(error))));
    }
  }

  static String _describe(Object error) => switch (error) {
    SiteGroupFileException(:final message) => message,
    PathAccessException() => l10n.noPermissionWriteThere,
    FileSystemException() => l10n.couldNotReadWriteFile,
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
    final phone = isPhoneLayout(context);
    final name = Text(
      group.label,
      style: context.text.messageBody,
      overflow: TextOverflow.ellipsis,
    );
    final kind = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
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
    );
    final size = Text(
      l10n.sizeSites(group.size),
      style: context.text.timestamp,
    );
    return Opacity(
      opacity: group.enabled ? 1 : 0.55,
      child: Container(
        height: phone ? null : 40,
        constraints: phone ? const BoxConstraints(minHeight: 56) : null,
        child: Row(
          children: [
            Expanded(
              child: phone
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 2,
                      children: [
                        name,
                        Row(
                          children: [
                            kind,
                            const SizedBox(width: 8),
                            Flexible(child: size),
                          ],
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Flexible(child: name),
                        const SizedBox(width: 8),
                        kind,
                        const SizedBox(width: 8),
                        size,
                      ],
                    ),
            ),
            if (!phone) ...[
              IconButton(
                tooltip: l10n.moveUp,
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                onPressed: first ? null : () => onMove(-1),
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                tooltip: l10n.moveDown,
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                onPressed: last ? null : () => onMove(1),
                icon: const Icon(Icons.arrow_downward),
              ),
            ],
            Builder(
              builder: (anchor) => IconButton(
                key: Key('site_group_more_${group.id}'),
                tooltip: l10n.more,
                iconSize: 16,
                visualDensity: phone ? null : VisualDensity.compact,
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
