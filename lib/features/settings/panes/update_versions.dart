// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_info.dart';
import '../../../theme/theme_context.dart';
import '../../updates/patch_notes.dart';
import '../../updates/release_feed.dart';
import '../../updates/release_version.dart';
import '../../updates/update_actions.dart';
import '../../updates/update_controller.dart';
import '../../updates/update_prefs.dart';
import '../widgets/settings_layout.dart';

/// Settings › Updates › Versions: every release from the last check; the
/// selected one lists what it adds compared to this version, or what going
/// back to it would take away.
class UpdateVersions extends ConsumerStatefulWidget {
  const UpdateVersions({super.key});

  @override
  ConsumerState<UpdateVersions> createState() => _UpdateVersionsState();
}

class _UpdateVersionsState extends ConsumerState<UpdateVersions> {
  String? _selected;
  bool _older = false;

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(updateControllerProvider);
    final channel = ref.watch(updatePrefsProvider).channel;
    final current = ReleaseVersion.tryParse(kAppVersion);
    final releases = [
      for (final r in status.releases)
        if (!r.preRelease || channel != UpdateChannel.stable) r,
    ]..sort((a, b) => b.version.compareTo(a.version));
    if (current == null || releases.isEmpty) {
      return SettingsCard(
        child: Text(
          status.phase == UpdatePhase.checking
              ? 'Asking GitHub…'
              : 'Check for updates to see the versions.',
          style: context.text.subtitle,
        ),
      );
    }

    final recent = [
      for (final r in releases)
        if (!(current > r.version)) r,
    ];
    final older = [
      for (final r in releases)
        if (current > r.version) r,
    ];
    final selectedTag =
        _selected ?? status.release?.tag ?? recent.lastOrNull?.tag;

    Widget card(ReleaseInfo release) => _VersionCard(
      key: Key('version_${release.tag}'),
      release: release,
      current: current,
      releases: releases,
      selected: release.tag == selectedTag,
      newest: status.release?.tag == release.tag,
      onTap: () => setState(() => _selected = release.tag),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final r in recent) card(r),
        if (older.isNotEmpty)
          _OlderRow(
            key: const Key('versions_older'),
            open: _older,
            count: older.length,
            onTap: () => setState(() => _older = !_older),
          ),
        if (_older)
          for (final r in older) card(r),
        Text(
          '• The lists come from “Quick patch notes” in each release; older '
          'releases use a list that ships with Hardline\n'
          '• Release notes ↗ opens the full text on GitHub',
          style: context.text.timestamp.copyWith(
            color: context.colors.textMuted,
            height: 1.6,
          ),
        ),
      ],
    );
  }
}

class _VersionCard extends ConsumerWidget {
  const _VersionCard({
    super.key,
    required this.release,
    required this.current,
    required this.releases,
    required this.selected,
    required this.newest,
    required this.onTap,
  });

  final ReleaseInfo release;
  final ReleaseVersion current;
  final List<ReleaseInfo> releases;
  final bool selected;
  final bool newest;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final installed = release.version.compareTo(current) == 0;
    final date = release.publishedAt?.toLocal();
    final tag = [
      if (release.preRelease) 'Pre-release',
      if (installed) 'Installed',
      if (date != null)
        '${date.year}-${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}',
    ].join(' · ');
    final dot = installed
        ? colors.success
        : release.version > current
        ? colors.warning
        : null;
    final comparison = selected && !installed
        ? compareReleases(releases, current: current, target: release)
        : null;
    final status = ref.watch(updateControllerProvider);
    final action = newest
        ? updateActionFor(ref, release)
        : selected && release.version.compareTo(current) < 0
        ? downgradeActionFor(context, ref, release)
        : null;

    return Material(
      color: colors.textHeader.withValues(alpha: selected ? 0.06 : 0.03),
      shape: context.shapes.rounded(
        14,
        BorderSide(
          color: colors.textHeader.withValues(alpha: selected ? 0.22 : 0.06),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: context.shapes.rounded(14),
        hoverColor: colors.textHeader.withValues(alpha: 0.03),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              Row(
                children: [
                  if (dot != null) ...[
                    Icon(Icons.circle, size: 8, color: dot),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    'Hardline ${release.version}',
                    style: context.text.username.copyWith(
                      color: colors.textHeader,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tag,
                      textAlign: TextAlign.right,
                      style: context.text.timestamp.copyWith(
                        color: colors.textMuted,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (comparison != null) ...[
                const SizedBox(height: 4),
                Text(
                  comparison.newer
                      ? 'What’s new compared to ${current.toString()}'
                      : 'What’s missing compared to ${current.toString()}',
                  style: context.text.fieldLabel,
                ),
                for (final (step, notes) in comparison.steps) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      step.version.toString(),
                      style: context.text.timestamp.copyWith(
                        color: colors.textHeader,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (notes.isEmpty)
                    Text(
                      'No list for this release.',
                      style: context.text.timestamp,
                    ),
                  for (final note in notes)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6, right: 8),
                          child: Icon(
                            Icons.circle,
                            size: 5,
                            color: comparison.newer
                                ? colors.accent
                                : colors.warning,
                          ),
                        ),
                        Expanded(
                          child: Text(note, style: context.text.messageBody),
                        ),
                      ],
                    ),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => openReleasePage(release),
                      child: const Text('Release notes ↗'),
                    ),
                    if (action != null)
                      FilledButton.icon(
                        key: const Key('version_install'),
                        onPressed: status.busy ? null : action.run,
                        icon: Icon(action.icon, size: 16),
                        label: Text(action.label),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The fold for releases older than this one, drawn like a version card.
class _OlderRow extends StatelessWidget {
  const _OlderRow({
    super.key,
    required this.open,
    required this.count,
    required this.onTap,
  });

  final bool open;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: Colors.transparent,
      shape: context.shapes.rounded(
        14,
        BorderSide(color: colors.textHeader.withValues(alpha: 0.1)),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: context.shapes.rounded(14),
        hoverColor: colors.textHeader.withValues(alpha: 0.03),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(
                open ? Icons.arrow_drop_down : Icons.arrow_right,
                size: 18,
                color: colors.textHeader,
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Text(
                  'Older versions',
                  style: context.text.username.copyWith(
                    color: colors.textHeader,
                  ),
                ),
              ),
              Text(
                count == 1 ? '1 release' : '$count releases',
                style: context.text.timestamp.copyWith(color: colors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
