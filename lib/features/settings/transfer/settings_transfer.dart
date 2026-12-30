// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Settings › System › Settings file: the dialogs around `settings_file.dart`
/// and putting an imported file into effect without a restart.
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;

import '../../../core/platform/file_dialog.dart';
import '../../../core/app_info.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/app_layout.dart';
import '../../../theme/theme_context.dart';
import '../../../theme/theme_controller.dart';
import '../../../theme/theme_library.dart';
import '../../activity/activity_prefs_controller.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../chat/attachments/media_prefs.dart';
import '../../chat/backgrounds/chat_background.dart';
import '../../chat/chat_prefs.dart';
import '../../chat/link_previews/link_preview_prefs.dart';
import '../../chat/link_previews/preview_template_prefs.dart';
import '../../chat/widgets/emoji_picker.dart';
import '../../home/home_prefs.dart';
import '../../hotkeys/hotkeys_controller.dart';
import '../../hotkeys/share_hotkey.dart';
import '../../notifications/quiet_hours.dart';
import '../../overlay/overlay_prefs_controller.dart';
import '../../people/own_status.dart';
import '../../rooms/directory/room_directory.dart';
import '../../search/search_prefs.dart';
import '../../shell/floating/pinned_dms.dart';
import '../../shell/floating/space_order.dart';
import '../../shell/floating/shell_prefs.dart';
import '../../updates/update_prefs.dart';
import '../../voice/call_view_prefs.dart';
import '../../voice/voice_prefs_controller.dart';
import '../security_prefs.dart';
import '../sync/settings_sync.dart';
import '../sync/settings_sync_ui.dart';
import '../sync/sync_items.dart';
import '../system/system_prefs.dart';
import '../verification/sas_display.dart';
import '../widgets/settings_layout.dart';
import 'settings_file.dart';
import '../../common/notice.dart';

/// The controllers that read each key, to build again from what was
/// imported. Account keys are by prefix.
final Map<String, List<ProviderOrFamily>> _readersOf = {
  'app_theme_v1': [themeControllerProvider],
  'theme_library_v1': [themeLibraryProvider, themeControllerProvider],
  'app_layout_v1': [layoutProvider],
  'shell_prefs_v1': [shellPrefsProvider],
  'home_cards_v1': [homeLayoutProvider],
  'space_cards_v1': [spaceLayoutProvider],
  'chat_backgrounds_v1': [chatBackgroundsProvider],
  'chat_prefs_v1': [chatPrefsProvider],
  'media_prefs_v1': [mediaPrefsProvider],
  'link_previews_v1': [linkPreviewPrefsProvider],
  'preview_templates_v1': [previewTemplatesProvider],
  'emoji_skin_tone_v1': [skinToneProvider],
  'search_index_v1': [searchIndexEnabledProvider],
  'room_directory_v1': [directoryServersProvider],
  'quiet_hours_v1': [quietHoursProvider],
  'call_view_v1': [callViewPrefsProvider],
  'overlay_prefs_v1': [overlayPrefsProvider],
  'call_hotkeys_v1': [hotkeysProvider],
  'app_hotkeys_v1': [appHotkeysProvider],
  'share_hotkey_target_v1': [shareHotkeyTargetProvider],
  'system_prefs_v1': [systemPrefsProvider],
  'security_prefs_v1': [securityPrefsProvider],
  'sas_display_v1': [sasDisplayProvider],
  'update_prefs_v1': [updatePrefsProvider],
  'activity_prefs_v1': [activityPrefsProvider],
  'own_status_v1': [ownStatusProvider],
  'pinned_dms_v1': [pinnedDmsProvider],
  'pinned_dms_top_v1': [pinnedTopDmsProvider],
  'quiet_hours_claim_v1': [quietHoursSwitchProvider],
  'dock_chats_v1': [dockedChatsProvider],
  'space_order_v1': [spaceOrderProvider],
  'voice_prefs_v1': [voicePrefsProvider],
};

/// The controllers that read preference [key], account keys by prefix.
List<ProviderOrFamily> settingReaders(String key) {
  final colon = key.indexOf(':');
  return _readersOf[colon < 0 ? key : key.substring(0, colon)] ?? const [];
}

/// Every key a settings file can hold has a reader above; a test checks.
@visibleForTesting
Set<String> get settingsWithReaders => _readersOf.keys.toSet();

/// Builds the controllers that read [changedKeys] again, so what was
/// imported shows at once instead of after a restart.
void reloadSettings(
  Iterable<String> changedKeys,
  void Function(ProviderOrFamily provider) invalidate,
) {
  for (final key in changedKeys) {
    settingReaders(key).forEach(invalidate);
  }
}

/// The account signed in in this window, if any.
String? _userId(ProviderContainer providers) {
  try {
    return providers.read(clientProvider).userID;
  } catch (_) {
    return null;
  }
}

/// Asks what to include and where to save, then writes the file.
///
/// Reads providers through the container, not the card's `WidgetRef`: the
/// dialogs and file pickers in between are long enough for the card to be
/// gone (settings closed), and a disposed ref throws.
Future<void> exportSettingsFile(BuildContext context) async {
  final providers = ProviderScope.containerOf(context, listen: false);
  final notices = Notices.of(context);
  final userId = _userId(providers);
  final options = await showDialog<_ExportOptions>(
    context: context,
    builder: (context) => _ExportDialog(userId: userId),
  );
  if (options == null) return;

  final today = DateTime.now().toIso8601String().substring(0, 10);
  try {
    final path = await chooseSaveLocation(
      suggestedName: 'hardline-$today$kSettingsFileExtension',
    );
    if (path == null) return;
    await providers.read(chatBackgroundsProvider.notifier).store();
    final text = encodeSettingsFile(
      providers.read(prefsProvider),
      accountUserId: options.withAccount ? userId : null,
      appVersion: kAppVersion,
    );
    await writeChosenText(path, text);
    notices.done(l10n.savedPath(path));
  } catch (error) {
    notices.failed(_describe(error));
  }
}

/// Picks a file, says what it will do, and puts the settings into effect.
///
/// Through the container for the reason [exportSettingsFile] gives; here a
/// disposed ref would also leave the settings written but never reloaded.
Future<void> importSettingsFile(BuildContext context) async {
  final providers = ProviderScope.containerOf(context, listen: false);
  final notices = Notices.of(context);
  final SettingsFile file;
  try {
    final picked = await fileDialog(
      () => openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: l10n.settingsFile, extensions: const ['json']),
        ],
      ),
    );
    if (picked == null) return;
    file = decodeSettingsFile(await picked.readAsString());
  } catch (error) {
    notices.failed(_describe(error));
    return;
  }
  if (!context.mounted) return;

  final userId = _userId(providers);
  final otherAccount =
      file.accountUserId != null && file.accountUserId != userId
      ? file.accountUserId
      : null;
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => _ImportDialog(
      otherAccount: otherAccount,
      synced: syncedGroupLabels(
        providers.read(settingsSyncProvider),
        // Not what the file leaves alone.
        only: (group) => syncedKeysOf(group).any(
          (key) =>
              file.settings.containsKey(key) ||
              file.accountUserId == userId && file.account.containsKey(key),
        ),
      ),
    ),
  );
  if (go != true) return;

  try {
    // It writes and shows what differs from the loaded preferences.
    await providers.read(chatBackgroundsProvider.notifier).store();
    final result = await applySettingsFile(
      providers.read(prefsProvider),
      file,
      userId: userId,
    );
    reloadSettings(result.changedKeys, providers.invalidate);
    notices.done(l10n.settingsImported);
  } catch (error) {
    notices.failed(_describe(error));
  }
}

String _describe(Object error) => switch (error) {
  SettingsFileException(reason: SettingsFileProblem.newerVersion) =>
    l10n.settingsFileTooNew,
  SettingsFileException() => l10n.notASettingsFile,
  PathAccessException() => l10n.noPermissionWriteThere,
  FileSystemException() => l10n.couldNotReadFile,
  _ => error.toString(),
};

/// The card in Settings › System.
class SettingsTransferCard extends StatelessWidget {
  const SettingsTransferCard({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsRow(
      title: l10n.allSettingsInOneFile,
      subtitle: l10n.settingsFileHint,
      trailing: Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            key: const Key('settings_import'),
            onPressed: () => importSettingsFile(context),
            child: Text(l10n.importEllipsis),
          ),
          FilledButton(
            key: const Key('settings_export'),
            onPressed: () => exportSettingsFile(context),
            child: Text(l10n.exportEllipsis),
          ),
        ],
      ),
    );
  }
}

class _ExportOptions {
  const _ExportOptions({required this.withAccount});

  final bool withAccount;
}

class _ExportDialog extends StatefulWidget {
  const _ExportDialog({required this.userId});

  final String? userId;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  bool _withAccount = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final userId = widget.userId;
    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.exportSettings, style: context.text.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.settingsFileContents, style: context.text.subtitle),
            if (userId != null) ...[
              const SizedBox(height: 12),
              SettingsSwitchTile(
                key: const Key('settings_export_account'),
                value: _withAccount,
                title: l10n.includeAccountSettings,
                subtitle: l10n.includeAccountSettingsHint(userId),
                onChanged: (on) => setState(() => _withAccount = on),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: const Key('settings_export_confirm'),
          onPressed: () => Navigator.of(
            context,
          ).pop(_ExportOptions(withAccount: _withAccount)),
          child: Text(l10n.exportEllipsis),
        ),
      ],
    );
  }
}

class _ImportDialog extends StatelessWidget {
  const _ImportDialog({required this.otherAccount, required this.synced});

  /// What goes to other computers, see [syncedGroupLabels].
  final String synced;

  /// Whose account settings the file has, when that is not this window's.
  final String? otherAccount;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final other = otherAccount;
    return AlertDialog(
      scrollable: true,
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.importSettingsQuestion, style: context.text.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.importSettingsReplaces, style: context.text.subtitle),
            if (synced.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                l10n.importSettingsSynced(synced),
                style: context.text.subtitle,
              ),
            ],
            if (other != null) ...[
              const SizedBox(height: 10),
              Text(
                l10n.importSettingsOtherAccount(other),
                style: context.text.subtitle,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: const Key('settings_import_confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.importSettings),
        ),
      ],
    );
  }
}
