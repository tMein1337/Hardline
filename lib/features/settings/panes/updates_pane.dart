// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_info.dart';
import '../../../theme/theme_context.dart';
import '../../updates/release_feed.dart';
import '../../updates/update_actions.dart';
import '../../updates/update_controller.dart';
import '../../updates/update_installer.dart';
import '../../updates/update_prefs.dart';
import '../widgets/settings_layout.dart';
import '../../../theme/app_layout.dart';
import 'update_versions.dart';

/// **Settings → Updates**: which releases to follow, and the one on offer.
class UpdatesPane extends ConsumerWidget {
  const UpdatesPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(updatePrefsProvider);
    final prefsController = ref.read(updatePrefsProvider.notifier);
    final status = ref.watch(updateControllerProvider);
    final method = ref.watch(updateInstallerProvider).method;

    return SettingsPane(
      title: 'Updates',
      description:
          'New versions are published as releases on GitHub. Hardline can '
          'look for them and install them for you.',
      children: [
        const SettingsLabel('This version'),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsRow(
                title: 'Hardline $kVersionLine',
                subtitle: _statusLine(status),
                trailing: FilledButton(
                  key: const Key('updates_check_now'),
                  onPressed: status.busy
                      ? null
                      : () =>
                            ref.read(updateControllerProvider.notifier).check(),
                  child: Text(
                    status.phase == UpdatePhase.checking
                        ? 'Checking…'
                        : 'Check now',
                  ),
                ),
              ),
              if (status.release case final release?) ...[
                const SettingsDivider(),
                _ReleaseCard(release: release, status: status),
              ] else if (status.phase == UpdatePhase.failed &&
                  status.error != null) ...[
                const SettingsDivider(),
                _ErrorLine(status.error!),
              ],
              const SettingsDivider(),
              Text(
                installMethodDescription(method),
                style: context.text.timestamp,
              ),
            ],
          ),
        ),
        if (ref.watch(layoutProvider).isFloating) ...[
          const SizedBox(height: 32),
          const SettingsLabel('Versions'),
          const UpdateVersions(),
        ],
        const SizedBox(height: 32),
        const SettingsLabel('Settings'),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSwitchTile(
                contentPadding: EdgeInsets.zero,
                value: prefs.checkAutomatically,
                title: 'Check for updates automatically',
                subtitle:
                    'Asks api.github.com shortly after start and every six '
                    'hours. GitHub sees your IP address and the Hardline '
                    'version, nothing else.',
                onChanged: prefsController.setCheckAutomatically,
              ),
              const SettingsDivider(),
              SettingsRow(
                title: 'Update channel',
                subtitle: prefs.channel == UpdateChannel.stable
                    ? 'Only finished releases.'
                    : 'Also pre-releases. They are tested less and may break '
                          'things.',
              ),
              const SizedBox(height: 8),
              SettingsChoice<UpdateChannel>(
                values: UpdateChannel.values,
                selected: prefs.channel,
                labelOf: (channel) => channel.label,
                onChanged: (channel) async {
                  await prefsController.setChannel(channel);
                  await ref.read(updateControllerProvider.notifier).check();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _statusLine(UpdateStatus status) => switch (status.phase) {
    // A failed download still has its release; the error is shown with it.
    UpdatePhase.failed when status.release != null =>
      'A newer version is available.',
    UpdatePhase.idle => 'Not checked yet.',
    UpdatePhase.checking => 'Asking GitHub…',
    UpdatePhase.upToDate => 'Up to date.',
    UpdatePhase.available ||
    UpdatePhase.downloading ||
    UpdatePhase.handedOver => 'A newer version is available.',
    UpdatePhase.failed => 'Something went wrong.',
  };
}

class _ReleaseCard extends ConsumerWidget {
  const _ReleaseCard({required this.release, required this.status});

  final ReleaseInfo release;
  final UpdateStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = context.text;
    final action = updateActionFor(ref, release);
    final published = release.publishedAt?.toLocal();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    release.title ?? 'Hardline ${release.version}',
                    style: text.username,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (release.preRelease) 'Pre-release',
                      if (published != null)
                        'published ${published.year}-'
                            '${published.month.toString().padLeft(2, '0')}-'
                            '${published.day.toString().padLeft(2, '0')}',
                    ].join(', '),
                    style: text.subtitle,
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => openReleasePage(release),
              child: const Text("What's new"),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: const Key('updates_install'),
              onPressed: status.busy ? null : action.run,
              icon: Icon(action.icon, size: 16),
              label: Text(action.label),
            ),
          ],
        ),
        if (status.phase == UpdatePhase.downloading) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(value: status.progress),
        ],
        if (status.phase == UpdatePhase.handedOver) ...[
          const SizedBox(height: 10),
          Text(
            'The disk image is open. Quit Hardline, drag it into Applications '
            'and replace the old copy.',
            style: text.subtitle,
          ),
        ],
        if (status.phase == UpdatePhase.failed && status.error != null) ...[
          const SizedBox(height: 10),
          _ErrorLine(status.error!),
        ],
      ],
    );
  }
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline, size: 16, color: colors.danger),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: context.text.subtitle.copyWith(color: colors.danger),
          ),
        ),
      ],
    );
  }
}
