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
import '../widgets/hardline_mark.dart';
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
    if (context.shapes.floating) {
      return _floating(context, ref, prefs, status, method);
    }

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

  /// The design board's page: this version as a card, two settings, and
  /// the version list beside them.
  Widget _floating(
    BuildContext context,
    WidgetRef ref,
    UpdatePrefsState prefs,
    UpdateStatus status,
    InstallMethod method,
  ) {
    final colors = context.colors;
    final text = context.text;
    final prefsController = ref.read(updatePrefsProvider.notifier);
    final (line, tint) = _floatingStatus(context, status);
    final note = text.timestamp.copyWith(color: colors.textMuted, height: 1.6);

    return SettingsPane(
      title: 'Updates',
      description: 'New versions come as releases on GitHub.',
      aside: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsLabel('Versions'),
          const UpdateVersions(),
          const SizedBox(height: 6),
          Text(_installNote(method), style: note),
        ],
      ),
      children: [
        const SettingsLabel('This version'),
        SettingsAsideCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const HardlineMark(),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hardline $kAppVersion',
                      style: text.title.copyWith(
                        fontSize: text.sized(17),
                        color: colors.textHeader,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: tint,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            line,
                            key: const Key('updates_status'),
                            style: text.timestamp.copyWith(
                              fontSize: text.sized(12.5),
                              color: tint,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              TextButton(
                key: const Key('updates_check_now'),
                onPressed: status.busy
                    ? null
                    : () => ref.read(updateControllerProvider.notifier).check(),
                child: Text(
                  status.phase == UpdatePhase.checking
                      ? 'Checking…'
                      : 'Check now',
                ),
              ),
            ],
          ),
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
        const SizedBox(height: 22),
        const SettingsLabel('Settings'),
        SettingsToggleRow(
          key: const Key('updates_auto'),
          value: prefs.checkAutomatically,
          title: 'Check for updates automatically',
          hint:
              'Asks api.github.com shortly after start and every six hours. '
              'GitHub sees your IP address and the Hardline version, nothing '
              'else.',
          onChanged: prefsController.setCheckAutomatically,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 176,
              child: Text(
                'Update channel',
                style: text.messageBody.copyWith(color: colors.textHeader),
              ),
            ),
            Expanded(
              child: SettingsChoice<UpdateChannel>(
                key: const Key('updates_channel'),
                values: UpdateChannel.values,
                selected: prefs.channel,
                labelOf: (channel) => switch (channel) {
                  UpdateChannel.stable => 'Stable',
                  UpdateChannel.preRelease => 'With pre-releases',
                },
                onChanged: (channel) async {
                  await prefsController.setChannel(channel);
                  await ref.read(updateControllerProvider.notifier).check();
                },
              ),
            ),
          ],
        ),
        if (prefs.channel == UpdateChannel.preRelease) ...[
          const SizedBox(height: 6),
          Text(
            '• Pre-releases are tested less and may break things.',
            style: note,
          ),
        ],
      ],
    );
  }

  static (String, Color) _floatingStatus(
    BuildContext context,
    UpdateStatus status,
  ) {
    final colors = context.colors;
    final checked = status.lastChecked;
    String ago() {
      if (checked == null) return '';
      final minutes = DateTime.now().difference(checked).inMinutes;
      if (minutes < 1) return ' Checked just now.';
      if (minutes < 60) return ' Checked $minutes min ago.';
      final hours = minutes ~/ 60;
      return hours < 24
          ? ' Checked $hours h ago.'
          : ' Checked ${hours ~/ 24} d ago.';
    }

    return switch (status.phase) {
      UpdatePhase.idle => ('Not checked yet.', colors.textMuted),
      UpdatePhase.checking => ('Asking GitHub…', colors.textMuted),
      UpdatePhase.upToDate => ('Up to date.${ago()}', colors.success),
      UpdatePhase.failed when status.release == null => (
        'Something went wrong.',
        colors.danger,
      ),
      _ => (
        'Hardline ${status.release?.version ?? ''} is available.'.replaceAll(
          '  ',
          ' ',
        ),
        colors.warning,
      ),
    };
  }

  static String _installNote(InstallMethod method) => switch (method) {
    InstallMethod.windowsSetup =>
      '• Windows: the setup runs and restarts Hardline.',
    InstallMethod.macosImage =>
      '• macOS: the disk image opens, then drag Hardline into Applications.',
    InstallMethod.nix =>
      '• Nix: your system configuration updates Hardline '
          '(nix flake update hardline).',
    InstallMethod.manual =>
      '• This copy cannot replace itself. New versions open their release '
          'page.',
  };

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
