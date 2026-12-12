// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'release_feed.dart';
import 'update_controller.dart';
import 'update_installer.dart';

/// What the update button says and does for this installation, shared by the
/// banner and the settings pane so the two never disagree.
class UpdateAction {
  const UpdateAction(this.label, this.icon, this.run);

  final String label;
  final IconData icon;
  final VoidCallback run;
}

/// The primary action for [release] on this machine.
UpdateAction updateActionFor(WidgetRef ref, ReleaseInfo release) {
  final installer = ref.read(updateInstallerProvider);
  final controller = ref.read(updateControllerProvider.notifier);
  if (installer.canInstall(release)) {
    return switch (installer.method) {
      InstallMethod.windowsSetup => UpdateAction(
        'Update and restart',
        Icons.system_update_alt,
        () => controller.install(),
      ),
      _ => UpdateAction('Download', Icons.download, () => controller.install()),
    };
  }
  return UpdateAction(
    'Open release page',
    Icons.open_in_new,
    () => openReleasePage(release),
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
      'Open release page',
      Icons.open_in_new,
      () => openReleasePage(release),
    );
  }
  Future<void> run() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Go back to ${release.version}?'),
        content: const Text(
          'Settings and data only newer versions know about may be ignored '
          'or lost. Your account and messages stay on the homeserver.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('downgrade_confirm'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Install older version'),
          ),
        ],
      ),
    );
    if (ok == true) await controller.install(release);
  }

  return switch (installer.method) {
    InstallMethod.windowsSetup => UpdateAction(
      'Install this version',
      Icons.history,
      run,
    ),
    _ => UpdateAction('Download', Icons.download, run),
  };
}

Future<void> openReleasePage(ReleaseInfo release) =>
    launchUrl(release.pageUrl, mode: LaunchMode.externalApplication);

/// What happens after the button, in one sentence, for the settings pane.
String installMethodDescription(InstallMethod method) => switch (method) {
  InstallMethod.windowsSetup =>
    'Updates are downloaded, checked against the published SHA-256 checksums '
        'and installed by the Hardline installer. Hardline closes for a moment '
        'and starts again by itself.',
  InstallMethod.macosImage =>
    'You choose where to save the disk image. It is checked against the '
        'published SHA-256 checksums and then opens. Quit Hardline, drag it '
        'into Applications and replace the old copy. If macOS refuses to open '
        'it, allow it under System Settings → Privacy & Security → Open '
        'Anyway.',
  InstallMethod.nix =>
    'This copy comes from the Nix store, so your system configuration '
        'updates it, not Hardline. With the flake input `hardline`, run '
        '`nix flake update hardline` and rebuild (for NixOS: '
        '`sudo nixos-rebuild switch`).',
  InstallMethod.manual =>
    'This copy was not installed by the Hardline installer (for example the '
        'portable zip), so it cannot replace itself. New versions are offered '
        'as a link to their release page.',
};
