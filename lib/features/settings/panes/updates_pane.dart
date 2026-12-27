// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_info.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../updates/patch_notes.dart';
import '../../updates/release_feed.dart';
import '../../updates/release_version.dart';
import '../../updates/update_actions.dart';
import '../../updates/update_controller.dart';
import '../../updates/update_installer.dart';
import '../../updates/update_prefs.dart';
import '../widgets/hardline_mark.dart';
import '../widgets/settings_layout.dart';
import 'update_versions.dart';
import '../../../l10n/l10n.dart';

/// **Settings → Updates**: which releases to follow, and the one on offer.
class UpdatesPane extends ConsumerWidget {
  const UpdatesPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(updatePrefsProvider);
    final status = ref.watch(updateControllerProvider);
    final method = ref.watch(updateInstallerProvider).method;
    return _floating(context, ref, prefs, status, method);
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
      title: l10n.updates,
      description: l10n.newVersionsComeReleases,
      aside: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsLabel(l10n.versions),
          const UpdateVersions(),
          const SizedBox(height: 6),
          Text(_installNote(method), style: note),
        ],
      ),
      children: [
        SettingsLabel(l10n.version2),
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
                      ? l10n.checking
                      : l10n.checkNow,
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
          Text(l10n.diskImageOpenQuit, style: text.subtitle),
        ],
        if (status.phase == UpdatePhase.failed && status.error != null) ...[
          const SizedBox(height: 10),
          _ErrorLine(status.error!),
        ],
        const SizedBox(height: 22),
        SettingsLabel(l10n.settings),
        SettingsToggleRow(
          key: const Key('updates_auto'),
          value: prefs.checkAutomatically,
          title: l10n.checkUpdatesAutomatically,
          hint: l10n.asksApiGithubCom,
          onChanged: prefsController.setCheckAutomatically,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 176,
              child: Text(
                l10n.updateChannel,
                style: text.messageBody.copyWith(color: colors.textHeader),
              ),
            ),
            Expanded(
              child: SettingsChoice<UpdateChannel>(
                key: const Key('updates_channel'),
                values: UpdateChannel.values,
                selected: prefs.channel,
                labelOf: (channel) => switch (channel) {
                  UpdateChannel.stable => l10n.stable,
                  UpdateChannel.preRelease => l10n.preReleases,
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
          Text(l10n.preReleasesTestedLess, style: note),
        ],
        const SizedBox(height: 22),
        SettingsLabel(l10n.whatSNewThisVersion),
        _InstalledNotes(status),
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
      if (minutes < 1) return l10n.checkedJustNow;
      if (minutes < 60) return l10n.checkedMinutesMinAgo(minutes);
      final hours = minutes ~/ 60;
      return hours < 24
          ? l10n.checkedHoursHAgo(hours)
          : l10n.checkedHoursDAgo(hours ~/ 24);
    }

    return switch (status.phase) {
      UpdatePhase.idle => (l10n.notCheckedYet, colors.textMuted),
      UpdatePhase.checking => (l10n.askingGitHub, colors.textMuted),
      UpdatePhase.upToDate => (l10n.upDateAgo(ago()), colors.success),
      UpdatePhase.failed when status.release == null => (
        l10n.somethingWentWrong2,
        colors.danger,
      ),
      _ => (
        status.release == null
            ? l10n.newerVersionAvailable
            : l10n.hardlineVersionAvailable(status.release!.version),
        colors.warning,
      ),
    };
  }

  static String _installNote(InstallMethod method) => switch (method) {
    InstallMethod.windowsSetup => l10n.windowsSetupRunsRestarts,
    InstallMethod.macosImage => l10n.macosDiskImageOpens,
    InstallMethod.nix => l10n.nixSystemConfigurationUpdates,
    InstallMethod.manual => l10n.copyCannotReplaceItself,
  };
}

/// The patch notes of the version that is running, whatever newer or older
/// one is selected in the version list.
class _InstalledNotes extends ConsumerWidget {
  const _InstalledNotes(this.status);

  final UpdateStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ReleaseVersion.tryParse(kAppVersion);
    final (:release, :notes) = current == null
        ? (release: null, notes: const <String>[])
        : installedPatchNotes(
            status.releases,
            current,
            saved: savedPatchNotes(ref.watch(prefsProvider)),
          );
    return SettingsCard(
      key: const Key('updates_installed_notes'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notes.isNotEmpty)
            PatchNoteLines(notes, dot: context.colors.accent)
          else
            Text(
              status.releases.isNotEmpty || current == null
                  ? l10n.noListRelease
                  : status.phase == UpdatePhase.checking
                  ? l10n.askingGitHub
                  : l10n.checkUpdatesSeeNotes,
              style: context.text.subtitle,
            ),
          if (release != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => openReleasePage(release),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: Text(l10n.releaseNotes),
              ),
            ),
          ],
        ],
      ),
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
