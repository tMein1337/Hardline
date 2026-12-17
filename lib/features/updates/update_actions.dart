// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'release_feed.dart';
import 'update_controller.dart';
import 'update_installer.dart';
import '../../l10n/l10n.dart';

/// What the update button says and does for this installation, shared by the
/// banner and the settings pane so the two never disagree.
class UpdateAction {
  const UpdateAction(
    this.label,
    this.icon,
    this.run, {
    this.opensReleasePage = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback run;

  /// Nothing to install here: the button only opens the release on GitHub,
  /// so a separate link there would be the same button twice.
  final bool opensReleasePage;
}

/// The primary action for [release] on this machine.
UpdateAction updateActionFor(WidgetRef ref, ReleaseInfo release) {
  final installer = ref.read(updateInstallerProvider);
  final controller = ref.read(updateControllerProvider.notifier);
  if (installer.canInstall(release)) {
    return switch (installer.method) {
      InstallMethod.windowsSetup => UpdateAction(
        l10n.updateRestart,
        Icons.system_update_alt,
        () => controller.install(),
      ),
      _ => UpdateAction(
        l10n.download,
        Icons.download,
        () => controller.install(),
      ),
    };
  }
  return UpdateAction(
    l10n.openReleasePage,
    Icons.open_in_new,
    () => openReleasePage(release),
    opensReleasePage: true,
  );
}

/// Going back to [release], older than this build.
///
/// Asks first: a newer Hardline may have changed what it stores in ways an
/// older one does not read.
UpdateAction downgradeActionFor(
  BuildContext context,
  WidgetRef ref,
  ReleaseInfo release,
) {
  final installer = ref.read(updateInstallerProvider);
  final controller = ref.read(updateControllerProvider.notifier);
  if (!installer.canInstall(release)) {
    return UpdateAction(
      l10n.openReleasePage,
      Icons.open_in_new,
      () => openReleasePage(release),
      opensReleasePage: true,
    );
  }
  Future<void> run() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.goBackVersion(release.version)),
        content: Text(l10n.settingsDataOnlyNewer),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('downgrade_confirm'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(l10n.installOlderVersion),
          ),
        ],
      ),
    );
    if (ok == true) await controller.install(release);
  }

  return switch (installer.method) {
    InstallMethod.windowsSetup => UpdateAction(
      l10n.installVersion,
      Icons.history,
      run,
    ),
    _ => UpdateAction(l10n.download, Icons.download, run),
  };
}

Future<void> openReleasePage(ReleaseInfo release) =>
    launchUrl(release.pageUrl, mode: LaunchMode.externalApplication);

/// What happens after the button, in one sentence, for the settings pane.
String installMethodDescription(InstallMethod method) => switch (method) {
  InstallMethod.windowsSetup => l10n.updatesDownloadedCheckedAgainst,
  InstallMethod.macosImage => l10n.chooseWhereSaveDisk,
  InstallMethod.nix => l10n.copyComesNixStore,
  InstallMethod.manual => l10n.copyNotInstalledHardline,
};
