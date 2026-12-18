// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/theme_context.dart';
import '../settings/settings_screen.dart';
import '../settings/settings_section.dart';
import 'update_actions.dart';
import 'update_controller.dart';
import 'update_prefs.dart';
import '../../l10n/l10n.dart';

/// A strip across the top of the shell when a newer release is out.
///
/// Zero-sized otherwise. Closing it skips that version until a newer one
/// appears; Settings → Updates still offers it.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(updateBannerReleaseProvider);
    if (release == null) return const SizedBox.shrink();
    final status = ref.watch(updateControllerProvider);
    final colors = context.colors;
    final text = context.text;
    final action = updateActionFor(ref, release);
    // "Try again" repeats what failed: a failed check checks again rather
    // than installing the release an earlier check found.
    final retryCheck = status.phase == UpdatePhase.failed && status.checkFailed;

    final String message = switch (status.phase) {
      UpdatePhase.downloading => l10n.downloadingHardlineVersion(
        release.version,
      ),
      UpdatePhase.handedOver => l10n.hardlineVersionOpenFinder(release.version),
      UpdatePhase.failed => status.error ?? l10n.updateFailed,
      _ => l10n.hardlineVersionAvailable(release.version),
    };

    return Container(
      key: const Key('update_banner'),
      decoration: BoxDecoration(
        color: colors.elevatedSurface,
        border: Border(
          left: BorderSide(
            color: status.phase == UpdatePhase.failed
                ? colors.danger
                : colors.accent,
            width: 3,
          ),
          bottom: BorderSide(color: colors.divider),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Icon(Icons.system_update_alt, size: 18, color: colors.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    message,
                    style: text.subtitle.copyWith(color: colors.textPrimary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  key: const Key('update_banner_details'),
                  onPressed: () => SettingsScreen.open(
                    context,
                    section: SettingsSection.updates,
                  ),
                  child: Text(l10n.updateDetails),
                ),
                if (status.phase != UpdatePhase.handedOver) ...[
                  const SizedBox(width: 4),
                  FilledButton.icon(
                    key: const Key('update_banner_action'),
                    onPressed: status.busy
                        ? null
                        : retryCheck
                        ? () => ref
                              .read(updateControllerProvider.notifier)
                              .check()
                        : action.run,
                    icon: Icon(
                      retryCheck ? Icons.refresh : action.icon,
                      size: 16,
                    ),
                    label: Text(
                      status.phase == UpdatePhase.failed
                          ? l10n.tryAgain
                          : action.label,
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                IconButton(
                  key: const Key('update_banner_dismiss'),
                  tooltip: l10n.notNowSkipVersion,
                  iconSize: 18,
                  onPressed: status.busy
                      ? null
                      : () => ref
                            .read(updatePrefsProvider.notifier)
                            .skip(release.version.toString()),
                  icon: Icon(Icons.close, color: colors.textMuted),
                ),
              ],
            ),
          ),
          if (status.phase == UpdatePhase.downloading)
            LinearProgressIndicator(minHeight: 2, value: status.progress),
        ],
      ),
    );
  }
}
