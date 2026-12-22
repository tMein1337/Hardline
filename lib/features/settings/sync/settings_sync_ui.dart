// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Settings › Account › Settings sync, and the question a computer asks when
/// it finds synced settings it does not use yet.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/time_format.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../settings_screen.dart';
import '../settings_section.dart';
import '../widgets/settings_layout.dart';
import 'settings_sync.dart';
import 'sync_items.dart';

class SettingsSyncSection extends ConsumerStatefulWidget {
  const SettingsSyncSection({super.key});

  @override
  ConsumerState<SettingsSyncSection> createState() =>
      _SettingsSyncSectionState();
}

class _SettingsSyncSectionState extends ConsumerState<SettingsSyncSection> {
  bool _what = false;
  bool _busy = false;

  Future<void> _toggle(bool on) async {
    final sync = ref.read(settingsSyncProvider.notifier);
    setState(() => _busy = true);
    try {
      if (!on) {
        await sync.turnOff();
      } else if (!await sync.differs()) {
        await sync.turnOn(useCopy: true);
      } else if (mounted) {
        await _askAndTurnOn(context, sync, ref.read(settingsSyncProvider));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Lets the settings all accounts here share follow this account.
  Future<void> _lead() async {
    final sync = ref.read(settingsSyncProvider.notifier);
    setState(() => _busy = true);
    try {
      if (!await sync.differs(lead: true)) {
        await sync.turnOn(useCopy: true, lead: true);
      } else if (mounted) {
        await _askAndTurnOn(
          context,
          sync,
          ref.read(settingsSyncProvider),
          lead: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setGroup(SyncGroup group, bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    final sync = ref.read(settingsSyncProvider.notifier);
    await sync.setGroup(group, on);
    if (on) _offerUndo(messenger, sync);
  }

  Future<void> _delete() async {
    final messenger = ScaffoldMessenger.of(context);
    final sync = ref.read(settingsSyncProvider.notifier);
    final colors = context.colors;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: colors.floatingSurface,
        title: Text(l10n.deleteSyncedCopyQuestion, style: context.text.title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(l10n.deleteSyncedCopyBody, style: context.text.subtitle),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
          ),
          TextButton(
            key: const Key('settings_sync_delete_confirm'),
            style: TextButton.styleFrom(
              backgroundColor: colors.danger.withValues(alpha: 0.12),
              foregroundColor: colors.danger,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (go != true) return;
    try {
      await sync.deleteCopy();
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.couldNotDeleteSyncedCopy('$error'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(settingsSyncProvider);
    if (!sync.verified && !sync.on) {
      return SettingsRow(
        title: l10n.syncSettings,
        subtitle: l10n.syncVerifyFirst,
        trailing: OutlinedButton(
          key: const Key('settings_sync_verify'),
          onPressed: () =>
              SettingsScreen.open(context, section: SettingsSection.sessions),
          child: Text(l10n.verify),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSwitchTile(
          key: const Key('settings_sync'),
          value: sync.on,
          title: l10n.syncSettings,
          subtitle: _status(sync),
          onChanged: _busy ? null : _toggle,
        ),
        if (sync.on) ...[
          if (sync.peopleOnly)
            SettingsRow(
              title: l10n.syncAllSettings,
              subtitle: switch (sync.leader) {
                final leader? => l10n.syncFollowsOther(leader),
                null => l10n.syncFollowsNobody,
              },
              trailing: OutlinedButton(
                key: const Key('settings_sync_lead'),
                onPressed: _busy ? null : _lead,
                child: Text(l10n.useThisAccount),
              ),
            ),
          SettingsMoreHeader(
            tapKey: const Key('settings_sync_what'),
            open: _what,
            label: l10n.whatToSync,
            onTap: () => setState(() => _what = !_what),
          ),
          if (_what)
            for (final group in SyncGroup.values)
              if (!sync.peopleOnly || group == SyncGroup.people)
                SettingsSwitchTile(
                  key: Key('settings_sync_${group.name}'),
                  value: sync.groups.contains(group),
                  title: _label(group),
                  subtitle: _hint(group),
                  onChanged: (on) => _setGroup(group, on),
                ),
        ],
        // Also with sync off here: the copy is there for the other computers,
        // or was left behind when deleting it failed halfway.
        if (sync.on || sync.hasCopy) ...[
          const SettingsDivider(),
          SettingsRow(
            title: l10n.syncedCopy,
            subtitle: l10n.syncedCopyHint,
            trailing: TextButton(
              key: const Key('settings_sync_delete'),
              style: TextButton.styleFrom(
                foregroundColor: context.colors.danger,
              ),
              onPressed: _delete,
              child: Text('${l10n.delete}…'),
            ),
          ),
        ],
      ],
    );
  }
}

String _status(SettingsSyncState sync) {
  if (!sync.on) return l10n.syncSettingsHint;
  if (!sync.verified) return l10n.syncVerifyFirst;
  return switch ((sync.problem, sync.changedAt, sync.changedBy)) {
    (SyncProblem.waiting, _, _) => l10n.syncWaiting,
    (SyncProblem.refused, _, _) => l10n.syncRefused,
    (SyncProblem.outdated, _, _) => l10n.syncOutdated,
    (_, final at?, final by?) => l10n.syncUpToDateFrom(
      formatMessageTimestamp(at),
      by,
    ),
    (_, final at?, _) => l10n.syncUpToDate(formatMessageTimestamp(at)),
    _ => l10n.syncStarting,
  };
}

String _label(SyncGroup group) => switch (group) {
  SyncGroup.appearance => l10n.appearance,
  SyncGroup.chat => l10n.chatAndNotifications,
  SyncGroup.calls => l10n.calls,
  SyncGroup.hotkeys => l10n.hotkeys,
  SyncGroup.people => l10n.pinnedChatsAndPeople,
};

String _hint(SyncGroup group) => switch (group) {
  SyncGroup.appearance => l10n.syncAppearanceHint,
  SyncGroup.chat => l10n.syncChatHint,
  SyncGroup.calls => l10n.syncCallsHint,
  SyncGroup.hotkeys => l10n.syncHotkeysHint,
  SyncGroup.people => l10n.syncPeopleHint,
};

/// True: use the synced settings. False: the other button, [otherwise].
/// Null: closed without an answer.
Future<bool?> _ask(
  BuildContext context,
  SettingsSyncState sync, {
  required String otherwise,
  String? otherwiseHint,
  bool dismissible = true,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: dismissible,
  builder: (context) => AlertDialog(
    backgroundColor: context.colors.floatingSurface,
    title: Text(l10n.useSyncedQuestion, style: context.text.title),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Text(
        [
          switch ((sync.changedAt, sync.changedBy)) {
            (final at?, final by?) => l10n.useSyncedBodyFrom(
              formatMessageTimestamp(at),
              by,
            ),
            (final at?, _) => l10n.useSyncedBodyWhen(
              formatMessageTimestamp(at),
            ),
            _ => l10n.useSyncedBody,
          },
          ?otherwiseHint,
        ].join('\n\n'),
        style: context.text.subtitle,
      ),
    ),
    actions: [
      if (dismissible)
        TextButton(
          key: const Key('settings_sync_ask_cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            l10n.cancel,
            style: TextStyle(color: context.colors.textMuted),
          ),
        ),
      OutlinedButton(
        key: const Key('settings_sync_ask_no'),
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(otherwise),
      ),
      FilledButton(
        key: const Key('settings_sync_ask_yes'),
        onPressed: () => Navigator.of(context).pop(true),
        child: Text(l10n.useSynced),
      ),
    ],
  ),
);

/// Switching sync on in the settings while there is a copy already.
Future<void> _askAndTurnOn(
  BuildContext context,
  SettingsSync sync,
  SettingsSyncState state, {
  bool lead = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final use = await _ask(
    context,
    state,
    otherwise: l10n.useThisComputers,
    otherwiseHint: l10n.useThisComputersHint,
  );
  if (use == null) return;
  await sync.turnOn(useCopy: use, lead: lead);
  _offerUndo(
    messenger,
    sync,
    use ? l10n.syncedSettingsInUse : l10n.thisComputersInUse,
  );
}

/// The question on a computer that found synced settings after signing in.
/// Asked once; the switch in the settings stays for later.
Future<void> askAboutSyncedSettings(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final sync = ref.read(settingsSyncProvider.notifier);
  final use = await _ask(
    context,
    ref.read(settingsSyncProvider),
    otherwise: l10n.notOnThisComputer,
    dismissible: false,
  );
  // Closed without an answer: asked again at the next start.
  if (use == null) return;
  if (use) {
    await sync.turnOn(useCopy: true);
    _offerUndo(messenger, sync);
    return;
  }
  await sync.turnOff();
  messenger.showSnackBar(
    SnackBar(
      content: Text(l10n.syncStaysOff),
      action: SnackBarAction(
        label: l10n.turnOnSync,
        onPressed: () async {
          await sync.turnOn(useCopy: true);
          _offerUndo(messenger, sync);
        },
      ),
      duration: _toastTime,
      persist: false,
    ),
  );
}

/// Long enough to see what the other settings look like.
const _toastTime = Duration(seconds: 10);

void _offerUndo(
  ScaffoldMessengerState messenger,
  SettingsSync sync, [
  String? message,
]) {
  if (!sync.canUndo) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: _toastTime,
        persist: false,
        content: Text(message ?? l10n.syncedSettingsInUse),
        action: SnackBarAction(
          label: l10n.undo,
          onPressed: () async {
            try {
              await sync.undo();
            } catch (error) {
              messenger.showSnackBar(
                SnackBar(content: Text(l10n.couldNotUndoSync('$error'))),
              );
            }
          },
        ),
      ),
    );
}
