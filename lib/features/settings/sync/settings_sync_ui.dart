// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Settings › Account › Settings sync, and the question a computer asks when
/// it finds synced settings it does not use yet.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../voice/push_to_talk.dart';
import '../../voice/voice_prefs_state.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/util/time_format.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_actions.dart';
import '../../accounts/active_client.dart';
import '../../accounts/browser_session.dart';
import '../../common/notice.dart';
import '../encryption/encryption_setup_dialog.dart';
import '../encryption/encryption_status.dart';
import '../settings_screen.dart';
import '../settings_section.dart';
import '../widgets/settings_layout.dart';
import 'settings_sync.dart';
import 'sync_items.dart';
import 'sync_store.dart';

class SettingsSyncSection extends ConsumerStatefulWidget {
  const SettingsSyncSection({super.key});

  @override
  ConsumerState<SettingsSyncSection> createState() =>
      _SettingsSyncSectionState();
}

class _SettingsSyncSectionState extends ConsumerState<SettingsSyncSection> {
  bool _what = false;
  bool _busy = false;
  bool _deleting = false;

  /// One change at a time. The offer to undo the one before goes with it: it
  /// would no longer take back what is on screen.
  Future<void> _change(
    Future<void> Function(SettingsSync sync, Notices? notices) work,
  ) async {
    final notices = Notices.maybeOf(context);
    _withdrawOffer(notices);
    setState(() => _busy = true);
    try {
      final sync = ref.read(settingsSyncProvider.notifier);
      await _orSay(notices, sync, () => work(sync, notices));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(bool on) => on
      ? _turnOn(lead: false)
      : _change((sync, notices) async {
          if (await _sentOrAsked(sync, notices)) await sync.turnOff();
        });

  /// Switching off ends what is on its way too: the last changes go first.
  /// False: it stays on, as answered.
  Future<bool> _sentOrAsked(
    SettingsSync sync,
    Notices? notices, [
    SyncGroup? group,
  ]) async {
    // Read now: the settings may be closed before the homeserver answers.
    final state = ref.read(settingsSyncProvider);
    final sent = await sync.flush(group: group);
    final text = [
      if (!sent) ...[l10n.signOutUnsent, ?whyUnsent(sync, group)],
      if (group == null && state.leadsOthers) l10n.leadEnds,
      // Off, a browser still does not keep them for good.
      if (group == null ? state.resets : state.resetGroups.contains(group))
        l10n.deleteSyncedCopyBrowser,
    ].join(' ');
    if (text.isEmpty) return true;
    if (!mounted && !sent) {
      // Nobody is there to ask about what would be lost.
      _notAsked(notices);
      return false;
    }
    if (!mounted) {
      // Nothing to lose: it was switched off all the same.
      notices?.info('${l10n.syncIsOff(_offLabel(group))} $text');
      return true;
    }
    return _confirm(
      context,
      title: group == null
          ? l10n.syncOffQuestion
          : l10n.syncGroupOffQuestion(_label(group)),
      text: text,
      action: sent ? l10n.turnOff : l10n.switchOffAnyway,
      key: const Key('settings_sync_off_anyway'),
    );
  }

  String _offLabel(SyncGroup? group) =>
      group == null ? l10n.settingsSync : _label(group);

  /// With [lead] the settings all accounts here share follow this account.
  Future<void> _turnOn({required bool lead}) => _change((sync, notices) async {
    final leader = ref.read(settingsSyncProvider).leader;
    if (!await sync.differs(lead: lead)) {
      if (lead && leader != null) {
        if (!mounted) return _notAsked(notices);
        if (!await _confirmLead(context, ref.read(settingsSyncProvider))) {
          return;
        }
      }
      final undo = await sync.turnOn(useCopy: true, lead: lead);
      _offerUndo(
        notices,
        sync,
        undo,
        lead ? l10n.followsThisAccount : _inUse(true),
      );
      return;
    }
    if (!mounted) return _notAsked(notices);
    final answer = await _ask(context, sync, lead: lead);
    if (answer == null) return;
    final use = answer == _Answer.synced;
    final undo = await sync.turnOn(useCopy: use, lead: lead, asked: true);
    if (!use) await _arrived(sync);
    _offerUndo(notices, sync, undo, _inUse(use));
  });

  /// There was something to ask, and the settings were closed before.
  void _notAsked(Notices? notices) => notices?.info(l10n.syncNotAsked);

  Future<void> _setGroup(SyncGroup group, bool on) => _change((
    sync,
    notices,
  ) async {
    final state = ref.read(settingsSyncProvider);
    // Otherwise there is nothing to send or to replace yet.
    final synced = state.on && _mayFollow(state, lead: false).contains(group);
    if (synced && !on && !await _sentOrAsked(sync, notices, group)) return;
    if (!synced || !on || !await sync.differs(group: group)) {
      await sync.setGroup(group, on);
      return;
    }
    if (!mounted) return _notAsked(notices);
    final answer = await _ask(context, sync, group: group);
    if (answer == null) return;
    final use = answer == _Answer.synced;
    final undo = await sync.setGroup(group, on, useCopy: use);
    if (!use) await _arrived(sync);
    _offerUndo(notices, sync, undo, _inUse(use));
  });

  Future<void> _delete() => _change((sync, notices) async {
    final colors = context.colors;
    final state = ref.read(settingsSyncProvider);
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: colors.floatingSurface,
        title: Text(l10n.deleteSyncedCopyQuestion, style: context.text.title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            [
              l10n.deleteSyncedCopyBody,
              if (state.leadsOthers) l10n.leadEnds,
              if (state.resets) l10n.deleteSyncedCopyBrowser,
            ].join(' '),
            style: context.text.subtitle,
          ),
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
    if (mounted) setState(() => _deleting = true);
    String? problem;
    try {
      await sync.deleteCopy();
    } on SyncInterrupted {
      problem = l10n.syncInterrupted;
    } on SyncCopyLeft catch (error) {
      problem = l10n.syncedCopyLeft('$error');
    } catch (error) {
      problem = l10n.couldNotDeleteSyncedCopy('$error');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
    problem == null
        ? notices?.done(l10n.syncedCopyDeleted)
        : notices?.failed(problem);
  });

  /// What this session lacks before it can sync, and the way there.
  Widget _keyRow(SettingsSyncState sync) {
    final status = ref.watch(encryptionStatusProvider);
    final (hint, action, VoidCallback? onPressed) = switch (status.value) {
      // Known in a moment.
      null when !status.hasError => (l10n.syncWaiting, null, null),
      EncryptionStatus(isComplete: true) => (l10n.syncWaiting, null, null),
      EncryptionStatus(available: false) => (
        l10n.encryptionUnavailableBuild,
        null,
        null,
      ),
      EncryptionStatus(needsSetup: true) => (
        l10n.syncNeedsEncryption,
        l10n.setUpEncryption,
        () => unawaited(EncryptionSetupDialog.show(context)),
      ),
      // Verified, but by an app that did not hand over the keys.
      EncryptionStatus(ownDeviceSigned: true) => (
        l10n.syncNeedsRecoveryKey,
        l10n.useRecoveryKey,
        () => unawaited(unlockWithRecoveryKey(context, ref)),
      ),
      _ => (l10n.syncVerifyFirst, l10n.verify, _openSessions),
    };
    // Without the recovery key, the page of the sessions has other ways.
    final lost = action == l10n.useRecoveryKey;
    return SettingsRow(
      title: l10n.syncSettings,
      subtitle: [
        hint,
        // What is changed here travels all the same. With sync on, a row of
        // its own says so.
        if (sync.leader case final leader? when !sync.on)
          _followsOther(sync, leader),
      ].join(' '),
      trailing: action == null
          ? null
          : Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: [
                if (lost)
                  TextButton(
                    key: const Key('settings_sync_lost_key'),
                    onPressed: _openSessions,
                    child: Text(l10n.keyLost),
                  ),
                OutlinedButton(
                  key: const Key('settings_sync_verify'),
                  onPressed: onPressed,
                  child: Text(action),
                ),
              ],
            ),
    );
  }

  void _openSessions() => unawaited(
    SettingsScreen.open(context, section: SettingsSection.sessions),
  );

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(settingsSyncProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sync.verified || sync.on)
          SettingsSwitchTile(
            key: const Key('settings_sync'),
            value: sync.on,
            title: l10n.syncSettings,
            subtitle: _status(sync),
            onChanged: _busy || (!sync.ready && !sync.on) ? null : _toggle,
          )
        else
          _keyRow(sync),
        if (sync.on) ...[
          if (!sync.verified) _keyRow(sync),
          if (sync.peopleOnly)
            SettingsRow(
              title: sync.groups.contains(SyncGroup.people)
                  ? l10n.syncAllSettings
                  : l10n.sharedSettings,
              subtitle: switch (sync.leader) {
                final leader? => _followsOther(sync, leader),
                null => l10n.syncFollowsNobody,
              },
              trailing: OutlinedButton(
                key: const Key('settings_sync_lead'),
                onPressed: _busy || !sync.ready || !sync.verified
                    ? null
                    : () => _turnOn(lead: true),
                child: Text(l10n.useThisAccount),
              ),
            ),
        ],
        // Before switching on too: what is not wanted is not replaced then.
        if (sync.on || (sync.verified && sync.ready)) ...[
          SettingsMoreHeader(
            tapKey: const Key('settings_sync_what'),
            open: _what,
            label: l10n.whatToSync,
            onTap: () => setState(() => _what = !_what),
          ),
          if (_what)
            for (final group in SyncGroup.values)
              // The others too when this account could take the lead: it does
              // so with what is selected here.
              if (_mayFollow(sync, lead: sync.on).contains(group))
                SettingsSwitchTile(
                  key: Key('settings_sync_${group.name}'),
                  value: sync.groups.contains(group),
                  title: _label(group),
                  subtitle: _mayFollow(sync, lead: false).contains(group)
                      ? _hint(group)
                      : l10n.syncOnceLeading(l10n.useThisAccount),
                  onChanged: _busy || !sync.ready || !sync.verified
                      ? null
                      : (on) => _setGroup(group, on),
                ),
        ],
        if (sync.undo case final undo?)
          SettingsRow(
            title: l10n.settingsFromBefore,
            subtitle: sync.undoing ? l10n.syncSending : _undoHint(undo),
            trailing: OutlinedButton(
              key: const Key('settings_sync_undo'),
              onPressed: _busy || sync.undoing
                  ? null
                  : () => _change(
                      (sync, notices) => _undo(notices, sync, undo.id),
                    ),
              child: Text(undo.back ? l10n.tryAgain : l10n.undo),
            ),
          ),
        // Also with sync off here: the copy is there for the other computers,
        // or was left behind when deleting it failed halfway.
        if (sync.on || sync.hasCopy) ...[
          const SettingsDivider(),
          SettingsRow(
            title: l10n.syncedCopy,
            subtitle: _deleting ? l10n.deletingSyncedCopy : l10n.syncedCopyHint,
            trailing: TextButton(
              key: const Key('settings_sync_delete'),
              style: TextButton.styleFrom(
                foregroundColor: context.colors.danger,
              ),
              onPressed: _busy ? null : _delete,
              child: Text('${l10n.delete}…'),
            ),
          ),
        ],
      ],
    );
  }
}

/// The groups this account has a say over here.
Set<SyncGroup> _mayFollow(SettingsSyncState sync, {required bool lead}) =>
    !lead && (sync.peopleOnly || sync.leader != null)
    ? const {SyncGroup.people}
    : SyncGroup.values.toSet().difference({
        if (!sync.hasHotkeys) SyncGroup.hotkeys,
      });

String _status(SettingsSyncState sync) {
  if (!sync.on) {
    if (!sync.ready && sync.leader == null) return l10n.syncWaiting;
    return [
      if (!sync.ready)
        l10n.syncWaiting
      else if (sync.deletedElsewhere)
        l10n.syncDeletedElsewhere
      else if (sync.newKeys)
        l10n.syncNewKeys
      else if (!sync.resets && sync.leader == null)
        l10n.syncSettingsHint,
      // Sync is off, and what is changed here travels all the same.
      if (sync.leader case final leader?) _followsOther(sync, leader),
      if (sync.resets) l10n.deleteSyncedCopyBrowser,
    ].join(' ');
  }
  if (!sync.verified) return l10n.syncPaused;
  if (sync.sending) return l10n.syncSending;
  if (sync.groups.intersection(_mayFollow(sync, lead: false)).isEmpty) {
    // The others below may be on, and count only once this account leads.
    return sync.peopleOnly
        ? l10n.syncGroupIsOff(_label(SyncGroup.people))
        : l10n.syncNothing;
  }
  return switch ((sync.problem, sync.changedAt, sync.changedBy)) {
    (SyncProblem.waiting, _, _) => l10n.syncWaiting,
    (SyncProblem.refused, _, _) => switch (sync.problemWith) {
      final group? => l10n.syncRefusedGroup(_label(group)),
      null => l10n.syncRefused,
    },
    (SyncProblem.outdated, _, _) => l10n.syncOutdated,
    (_, final at?, final by?) => l10n.syncUpToDateFrom(
      formatMessageTimestamp(at),
      by,
    ),
    (_, final at?, _) => l10n.syncUpToDate(formatMessageTimestamp(at)),
    _ => l10n.syncStarting,
  };
}

String _followsOther(SettingsSyncState sync, String leader) => [
  sync.leaderGroups.isEmpty
      ? l10n.syncOtherHasNone(leader)
      : l10n.syncFollowsOther(leader, _labels(sync.leaderGroups)),
  // Each account has its own here.
  if (sync.leaderGroups.contains(SyncGroup.calls) ||
      sync.leaderGroups.contains(SyncGroup.hotkeys))
    l10n.syncOwnCallsStay,
].join(' ');

/// Whether what is deleted in [group] here goes on other computers too.
bool isSynced(WidgetRef ref, SyncGroup group) => syncedGroupLabels(
  ref.read(settingsSyncProvider),
  only: (synced) => synced == group,
).isNotEmpty;

/// Asks before something called [name] in [group] is deleted on the other
/// computers too. Where it only goes here, nothing is asked.
Future<bool> confirmDeletedElsewhere(
  BuildContext context,
  WidgetRef ref,
  SyncGroup group,
  String name,
) async =>
    !isSynced(ref, group) ||
    await _confirm(
      context,
      title: l10n.deleteName2(name),
      text: l10n.deletedElsewhereToo,
      action: l10n.delete,
      key: const Key('settings_sync_delete_elsewhere'),
    );

/// The names of the groups that go to other computers from here, through this
/// account or the leading one. Empty when there are none.
String syncedGroupLabels(
  SettingsSyncState sync, {
  bool Function(SyncGroup group)? only,
}) => _labels(
  {
    if (sync.on) ...sync.groups.intersection(_mayFollow(sync, lead: false)),
    ...sync.leaderGroups,
  }.where(only ?? (_) => true).toSet(),
);

String _labels(Set<SyncGroup> groups) => [
  for (final group in SyncGroup.values)
    if (groups.contains(group)) _label(group),
].join(', ');

/// The names of [kinds] of entries, see [SyncJoin].
String _entries(Set<String> kinds) => {
  for (final kind in kinds)
    ?switch (kind) {
      'chat_backgrounds_v1/overrides' => l10n.syncEntriesBackgrounds,
      'room_directory_v1/servers' => l10n.syncEntriesServers,
      'preview_templates_v1/disabled' => l10n.syncEntriesTemplates,
      'security_prefs_v1/trustedSites' => l10n.syncEntriesSites,
      'pinned_dms_v1/entries' ||
      'pinned_dms_top_v1/entries' ||
      'dock_chats_v1/entries' => l10n.syncEntriesPins,
      'activity_prefs_v1/following' => l10n.syncEntriesFollowing,
      'voice_prefs_v1/users' => l10n.syncEntriesVolumes,
      _ => null,
    },
}.join(', ');

/// The names of [kinds] of things somebody made, see [SyncJoin].
String _creations(Set<String> kinds) => {
  for (final kind in kinds)
    if (kind.startsWith('theme_library_v1/'))
      l10n.syncOwnThemes
    else if (kind.startsWith('preview_templates_v1/'))
      l10n.syncOwnTemplates
    else
      l10n.syncOwnSites,
}.join(', ');

String _undoHint(SyncUndo undo) => [
  if (undo.back)
    l10n.undoNotElsewhere
  else if (undo.group case final group?)
    l10n.undoTurnsGroupOff(_label(group))
  else if (undo.off)
    l10n.undoTurnsSyncOff
  else
    l10n.undoBringsBack,
  if (undo.elsewhere && !undo.back) l10n.undoElsewhere,
  l10n.settingsFromBeforeHint,
].join(' ');

String _label(SyncGroup group) => switch (group) {
  SyncGroup.appearance => l10n.appearance,
  SyncGroup.chat => l10n.chatAndNotifications,
  SyncGroup.privacy => l10n.privacy,
  SyncGroup.calls => l10n.calls,
  SyncGroup.hotkeys => l10n.hotkeys,
  SyncGroup.people => l10n.pinnedChatsAndPeople,
};

String _hint(SyncGroup group) => switch (group) {
  SyncGroup.appearance => l10n.syncAppearanceHint,
  SyncGroup.chat => l10n.syncChatHint,
  SyncGroup.privacy => l10n.syncPrivacyHint,
  SyncGroup.calls => l10n.syncCallsHint,
  SyncGroup.hotkeys => l10n.syncHotkeysHint,
  SyncGroup.people => l10n.syncPeopleHint,
};

String _noLongerFollows(SettingsSyncState sync, String leader) => [
  if (sync.leaderGroups.isNotEmpty)
    l10n.noLongerFollows(leader, _labels(sync.leaderGroups)),
  if (sync.leaderUnsent) l10n.leaderUnsent,
].join(' ');

/// Asks before the shared settings stop following another account.
Future<bool> _confirmLead(BuildContext context, SettingsSyncState sync) async =>
    sync.leaderGroups.isEmpty ||
    await _confirm(
      context,
      title: l10n.useThisAccountQuestion,
      text: _noLongerFollows(sync, sync.leader ?? ''),
      action: l10n.useThisAccount,
      key: const Key('settings_sync_lead_confirm'),
    );

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  required Key key,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: context.colors.floatingSurface,
        title: Text(title, style: context.text.title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(text, style: context.text.subtitle),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(
              l10n.cancel,
              style: TextStyle(color: context.colors.textMuted),
            ),
          ),
          FilledButton(
            key: key,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

enum _Answer {
  /// The synced settings, here too.
  synced,

  /// The ones of this computer, everywhere.
  own,

  /// No sync on this computer.
  off,
}

/// Null: closed without an answer.
///
/// In the settings there is no [_Answer.off]. The question after signing in
/// ([afterSignIn]) has it in the place of [_Answer.own], or, where that may be
/// wanted, both.
Future<_Answer?> _ask(
  BuildContext context,
  SettingsSync service, {
  SyncGroup? group,
  bool lead = false,
  bool afterSignIn = false,
}) {
  final sync = service.now;
  final asked = group == null
      ? sync.groups.intersection(_mayFollow(sync, lead: lead))
        // In sync already, and stays as it is.
        .difference({if (lead && sync.on) SyncGroup.people})
      : {group};
  final newer = asked.intersection(sync.newer);
  final copies = (group == null ? sync.copies : asked).difference(newer);
  final both = asked.intersection(copies);
  final again = afterSignIn && sync.again;
  // Sync was on here, or there is something that was chosen here: any of the
  // three may be what is wanted. On a new computer "Use this computer's" would
  // only be a way to lose everything.
  final three = afterSignIn && (again || service.replacesOwn(both));
  // Nor is there anything it could replace when only a newer Hardline can.
  final useOwn =
      (!afterSignIn || three) &&
      (newer.isEmpty || asked.difference(newer).isNotEmpty);
  // Only what it comes to here: a warning that is always there is not read.
  final joins = service.joins(both);
  final replaced = service.replaces(both);
  final here = _entries(joins.here);
  final there = _entries(joins.there);
  final combined = _creations({...joins.added, if (useOwn) ...joins.taken});
  final rest = asked.difference(copies).difference(newer);
  final undoable =
      replaced.isNotEmpty || joins.added.isNotEmpty || joins.taken.isNotEmpty;
  return showDialog<_Answer>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      backgroundColor: context.colors.floatingSurface,
      title: Text(l10n.useSyncedQuestion, style: context.text.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Text(
          [
                [
                  if (again)
                    sync.deletedElsewhere
                        ? l10n.askAgainDeleted
                        : l10n.askAgainKeys,
                  if (group == null && !lead)
                    ?switch ((sync.changedAt, sync.changedBy)) {
                      (final at?, final by?) => l10n.syncedLastChangedOn(
                        formatMessageTimestamp(at),
                        by,
                      ),
                      (final at?, _) => l10n.syncedLastChanged(
                        formatMessageTimestamp(at),
                      ),
                      _ => null,
                    },
                ],
                [
                  if (replaced.isNotEmpty)
                    l10n.useSyncedReplacesGroup(_labels(replaced))
                  else if (!undoable && rest.isEmpty && newer.isEmpty)
                    l10n.useSyncedSame,
                  if (here.isNotEmpty) l10n.useSyncedRemoves(here),
                  if (combined.isNotEmpty)
                    useOwn
                        ? l10n.useSyncedCombines(combined)
                        : l10n.useSyncedCombinesOnly(combined),
                  if (sync.otherAccounts &&
                      replaced.any((group) => group != SyncGroup.people))
                    l10n.useSyncedAllAccounts,
                  if (replaced.contains(SyncGroup.hotkeys))
                    l10n.useSyncedPushToTalk,
                  if (newer.isNotEmpty) l10n.useSyncedNewer(_labels(newer)),
                  if (rest.isNotEmpty) l10n.useSyncedAdds(_labels(rest)),
                ],
                [
                  if (lead)
                    if (sync.leader case final other?)
                      _noLongerFollows(sync, other),
                  if (afterSignIn) l10n.laterChangesToo,
                  if (undoable) l10n.useSyncedUndo,
                ],
                [
                  if (useOwn && replaced.isNotEmpty) l10n.useThisComputersHint,
                  if (useOwn && newer.isNotEmpty)
                    l10n.useThisComputersNewer(_labels(newer)),
                  if (useOwn && there.isNotEmpty)
                    l10n.useThisComputersRemoves(there),
                ],
              ]
              .where((part) => part.isNotEmpty)
              .map((p) => p.join(' '))
              .join('\n\n'),
          style: context.text.subtitle,
        ),
      ),
      actions: [
        TextButton(
          key: const Key('settings_sync_ask_cancel'),
          onPressed: () =>
              Navigator.of(context).pop(three ? _Answer.off : null),
          child: Text(
            three
                ? l10n.notOnThisComputer
                : afterSignIn
                ? l10n.later
                : l10n.cancel,
            style: TextStyle(color: context.colors.textMuted),
          ),
        ),
        if (useOwn || afterSignIn && !three)
          OutlinedButton(
            key: const Key('settings_sync_ask_no'),
            onPressed: () => Navigator.of(
              context,
            ).pop(afterSignIn && !three ? _Answer.off : _Answer.own),
            child: Text(
              afterSignIn && !three
                  ? l10n.notOnThisComputer
                  : l10n.useThisComputers,
            ),
          ),
        FilledButton(
          key: const Key('settings_sync_ask_yes'),
          onPressed: () => Navigator.of(context).pop(_Answer.synced),
          child: Text(l10n.useSynced),
        ),
      ],
    ),
  );
}

/// The question on a computer that found synced settings after signing in.
/// Asked once; the switch in the settings stays for later.
Future<void> askAboutSyncedSettings(BuildContext context, WidgetRef ref) async {
  final notices = Notices.maybeOf(context);
  final navigator = Navigator.of(context);
  final sync = ref.read(settingsSyncProvider.notifier);
  final answer = await _ask(context, sync, afterSignIn: true);
  // Closed without an answer: asked again at the next start.
  if (answer == null) return;
  Future<void> turnOn(bool useCopy, {bool asked = true}) async {
    final undo = await sync.turnOn(useCopy: useCopy, asked: asked);
    if (!useCopy) await _arrived(sync);
    // No switch in sight that would say it.
    _offerUndo(notices, sync, undo, _inUse(useCopy), always: true);
  }

  // It is not asked again before the next start, so trying again is offered.
  Future<void> carryOut() => _orSay(
    notices,
    sync,
    () async {
      if (answer != _Answer.off) return turnOn(answer == _Answer.synced);
      await sync.turnOff();
      _offer(
        notices,
        sync,
        l10n.syncStaysOff,
        l10n.turnOnSync,
        () => _orSay(notices, sync, () async {
          // The synced settings were not wanted a moment ago.
          if (!await sync.differs() || !navigator.mounted) {
            return turnOn(true, asked: false);
          }
          final answer = await _ask(navigator.context, sync);
          if (answer != null) await turnOn(answer == _Answer.synced);
        }),
      );
    },
    orAgain: (text) => _offer(
      notices,
      sync,
      text,
      l10n.tryAgain,
      carryOut,
      kind: NoticeKind.failed,
    ),
  );
  await carryOut();
}

/// Says that sync has ended here, and why.
void sayThatSyncStopped(BuildContext context, SettingsSyncState sync) =>
    Notices.maybeOf(context)?.info(
      '${l10n.settingsSync}: '
      '${sync.newKeys ? l10n.syncNewKeys : l10n.syncDeletedElsewhere}',
    );

/// Says that push-to-talk went on or off with the synced settings, as it is in
/// [voice] now.
void sayThatPushToTalkChanged(BuildContext context, VoicePrefsState voice) =>
    Notices.maybeOf(
      context,
    )?.info(_pushToTalkText(voice), duration: const Duration(seconds: 10));

/// Says why, when [work] came to nothing. [orAgain] says it where trying
/// again can help.
Future<void> _orSay(
  Notices? notices,
  SettingsSync sync,
  Future<void> Function() work, {
  void Function(String text)? orAgain,
}) async {
  orAgain ??= (text) => notices?.failed(text);
  try {
    await work();
  } on SyncInterrupted {
    notices?.failed(l10n.syncInterrupted);
  } on SyncNotReady {
    orAgain(l10n.syncNotReady);
  } on SyncNeedsKey {
    notices?.failed(_lacks(sync.encryption));
  } on SyncCopyGone {
    notices?.failed(l10n.syncDeletedElsewhere);
  } catch (error) {
    orAgain(l10n.syncNotChanged('$error'));
  }
}

String _inUse(bool synced) =>
    synced ? l10n.syncedSettingsInUse : l10n.thisComputersInUse;

/// Waits for the homeserver, but not for long: "follow this one" is only true
/// once it has the settings.
Future<void> _arrived(SettingsSync sync) =>
    sync.sent.timeout(const Duration(seconds: 4), onTimeout: () {});

/// Says that it is [done], and offers to take it back with [undo]. Null:
/// nothing was replaced, and the switch says enough, unless it is to be said
/// [always].
void _offerUndo(
  Notices? notices,
  SettingsSync sync,
  int? undo,
  String done, {
  bool always = false,
}) {
  if (undo == null && !always) return;
  final text = switch (sync.problem) {
    _ when sync.isSending && done == l10n.thisComputersInUse =>
      l10n.syncSending,
    SyncProblem.waiting => l10n.syncWaiting,
    SyncProblem.refused => l10n.syncRefused,
    SyncProblem.outdated => l10n.syncOutdated,
    _ => done,
  };
  final kind = switch (sync.problem) {
    _ when text == done => NoticeKind.done,
    SyncProblem.refused => NoticeKind.failed,
    _ => NoticeKind.info,
  };
  if (undo == null) {
    _say(notices, kind, _withVoice(sync, text));
    return;
  }
  _offer(
    notices,
    sync,
    _withVoice(sync, text),
    l10n.undo,
    () => _undo(notices, sync, undo),
    kind: kind,
  );
}

/// [text], which takes the place of [sayThatPushToTalkChanged] if that was
/// said just now.
String _withVoice(SettingsSync sync, String text) =>
    sync.voiceJustChanged ? '$text ${_pushToTalkText(sync.voice)}' : text;

String _pushToTalkText(VoicePrefsState voice) {
  if (!voice.pushToTalkActive) return l10n.syncPushToTalkOff;
  final key = pushToTalkKeyLabel(voice.pushToTalkKey);
  return voice.selfMuted
      ? l10n.syncPushToTalkOnMuted(key)
      : l10n.syncPushToTalkOn(key);
}

Future<void> _undo(Notices? notices, SettingsSync sync, int undo) async {
  final back = sync.now.undo;
  final off = switch (back) {
    _ when back?.id != undo => null,
    SyncUndo(:final group?) => _label(group),
    SyncUndo(off: true) => l10n.settingsSync,
    _ => null,
  };
  final undone = [
    l10n.settingsAreBack,
    if (off != null) l10n.syncIsOff(off),
  ].join(' ');
  try {
    final done = await sync.undo(undo);
    _say(
      notices,
      done ? NoticeKind.done : NoticeKind.info,
      _withVoice(sync, done ? undone : l10n.undoGone),
    );
  } on SyncInterrupted {
    notices?.failed(l10n.syncInterrupted);
  } on SyncNeedsKey {
    notices?.failed(l10n.couldNotUndoSync(_lacks(sync.encryption)));
  } catch (error) {
    _offer(
      notices,
      sync,
      l10n.couldNotUndoSync(
        error is SyncNotReady ? l10n.syncNotReady : '$error',
      ),
      l10n.tryAgain,
      () => _undo(notices, sync, undo),
      kind: NoticeKind.failed,
    );
  }
}

/// Up long enough to see what the other settings look like, and so perhaps
/// still there when another account is open. The [action] is not for that one.
void _offer(
  Notices? notices,
  SettingsSync sync,
  String text,
  String action,
  VoidCallback onPressed, {
  NoticeKind kind = NoticeKind.done,
}) {
  final session = sync.session;
  final offer = NoticeAction(
    label: action,
    onPressed: () => sync.session == session
        ? onPressed()
        : notices?.info(l10n.otherAccountOpen),
  );
  _offered = offer;
  _say(
    notices,
    kind,
    text,
    action: offer,
    duration: const Duration(seconds: 10),
  );
}

/// The last offer made here, see [_withdrawOffer].
NoticeAction? _offered;

/// Takes back the offer to undo a change, once the next one is under way.
void _withdrawOffer(Notices? notices) {
  if (_offered case final offer?) notices?.withdraw(offer);
  _offered = null;
}

void _say(
  Notices? notices,
  NoticeKind kind,
  String text, {
  NoticeAction? action,
  Duration? duration,
}) => switch (kind) {
  NoticeKind.done => notices?.done(text, action: action, duration: duration),
  NoticeKind.info => notices?.info(text, action: action, duration: duration),
  NoticeKind.failed => notices?.failed(
    text,
    action: action,
    duration: duration,
  ),
};

/// [confirmSignOut] for [userId], with what it means for settings sync.
Future<SignOutChoice?> askSignOut(
  BuildContext context,
  WidgetRef ref, {
  required String userId,
  String? account,
}) {
  final stored = StoredSync.read(ref.read(prefsProvider), userId);
  final synced = stored?.on ?? false;
  // Not [ref]: what it belongs to can be gone while the dialog is up.
  final sync = ref.read(settingsSyncProvider.notifier);
  return confirmSignOut(
    context,
    account: account,
    removesSynced: resetsBrowser(ref, userId),
    endsLead: leadsOthers(ref.read(prefsProvider), userId),
    // The last changes go first: afterwards they may be nowhere else. Those
    // of an account that is not open can only be sent by opening it.
    send: synced && account == null ? sync.flush : null,
    why: () => whyUnsent(sync),
    unsent: synced && account != null && stored!.pending.isNotEmpty
        ? l10n.signOutUnsentOther
        : null,
  );
}

/// What keeps changes from being sent that waiting does not help with. With
/// [only], those of that group.
String? whyUnsent(SettingsSync service, [SyncGroup? only]) {
  final sync = service.now;
  return switch (sync.problem) {
    _ when !sync.verified => _lacks(service.encryption),
    SyncProblem.refused => switch (sync.problemWith) {
      final group? when only != null && group != only => null,
      final group? => l10n.syncRefusedWhich(_label(group)),
      null => l10n.syncRefused,
    },
    SyncProblem.outdated when only == null || sync.newer.contains(only) =>
      l10n.syncOutdated,
    _ => null,
  };
}

/// What a session without the key lacks, see [_SettingsSyncSectionState._keyRow].
String _lacks(EncryptionStatus? status) => switch (status) {
  EncryptionStatus(isComplete: true) => l10n.syncWaiting,
  EncryptionStatus(available: false) => l10n.encryptionUnavailableBuild,
  EncryptionStatus(needsSetup: true) => l10n.syncNeedsEncryption,
  EncryptionStatus(ownDeviceSigned: true) => l10n.syncNeedsRecoveryKey,
  _ => l10n.syncVerifyFirst,
};

bool _leaving = false;

/// Signs [account] out with [signOut], and asks how to go on when its settings
/// could not be kept. [context] has to outlive the settings. With [inCall],
/// trying ends a call.
Future<void> signOutKeeping(
  BuildContext context, {
  required String account,
  required bool keep,
  required Future<SignOutResult> Function({required bool keepSettings}) signOut,
  bool inCall = false,
}) async {
  var keepSettings = keep;
  while (true) {
    final result = await signOut(keepSettings: keepSettings);
    if (result == SignOutResult.done || !context.mounted) return;
    final over = result == SignOutResult.sessionOver;
    final again = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: context.colors.floatingSurface,
        title: Text(
          over ? l10n.logOut2 : l10n.stillSignedIn,
          style: context.text.title,
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            [
              over
                  ? l10n.settingsCannotBeKept(account)
                  : l10n.couldNotKeepSettings(account),
              if (inCall) l10n.callHasEnded,
            ].join(' '),
            style: context.text.subtitle,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              l10n.cancel,
              style: TextStyle(color: context.colors.textMuted),
            ),
          ),
          TextButton(
            key: const Key('sign_out_without'),
            style: TextButton.styleFrom(foregroundColor: context.colors.danger),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.logOutWithoutSettings),
          ),
          if (!over)
            FilledButton(
              key: const Key('sign_out_again'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.tryAgain),
            ),
        ],
      ),
    );
    if (again == null) return;
    keepSettings = again;
  }
}

/// Before another account is opened or added. In a browser that ends one that
/// does not stay logged in, and with it the settings that came with it and
/// the changes that were not sent. False: stay, or asked already.
Future<bool> askBeforeLeaving(BuildContext context, WidgetRef ref) async {
  final sync = ref.read(settingsSyncProvider.notifier);
  final userId = ref.read(clientProvider).userID;
  if (!sync.browser ||
      userId == null ||
      staysLoggedIn(ref.read(activeClientProvider).storageKey)) {
    return true;
  }
  if (_leaving) return false;
  _leaving = true;
  try {
    return await sendBeforeLeaving(
      context,
      sync.flush,
      why: () => whyUnsent(sync),
      resets: resetsBrowser(ref, userId),
      endsLead: leadsOthers(ref.read(prefsProvider), userId),
    );
  } finally {
    _leaving = false;
  }
}

/// Waits for [send], in sight when it takes a moment, and asks when it did
/// not work. Asks in any case when the browser [resets] its settings.
Future<bool> sendBeforeLeaving(
  BuildContext context,
  Future<bool> Function() send, {
  String? Function()? why,
  bool resets = false,
  bool endsLead = false,
}) async {
  final sending = send();
  if (!resets) {
    final soon = await Future.any<bool?>([
      sending,
      Future.delayed(const Duration(milliseconds: 200)),
    ]);
    if (soon ?? false) return true;
    if (!context.mounted) return false;
  }
  return await showDialog<bool>(
        context: context,
        builder: (_) => _LeavingDialog(
          sending,
          why: why,
          resets: resets,
          endsLead: endsLead,
        ),
      ) ??
      false;
}

class _LeavingDialog extends StatefulWidget {
  const _LeavingDialog(
    this.sent, {
    required this.why,
    required this.resets,
    required this.endsLead,
  });

  final Future<bool> sent;
  final String? Function()? why;
  final bool resets;
  final bool endsLead;

  @override
  State<_LeavingDialog> createState() => _LeavingDialogState();
}

class _LeavingDialogState extends State<_LeavingDialog> {
  /// Null: still sending.
  bool? _sent;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.sent.then((sent) {
        // Cancelled meanwhile, it is on screen a moment longer.
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route == null || !route.isActive) return;
        // Never on by itself: somebody may still be reading.
        setState(() => _sent = sent);
      }),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    backgroundColor: context.colors.floatingSurface,
    title: Text(l10n.logOut2, style: context.text.title),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Text(
        [
          l10n.leaveEnds,
          if (widget.endsLead) l10n.leadEnds,
          if (widget.resets) l10n.signOutRemovesSynced,
          if (_sent == null) l10n.syncSending,
          if (_sent == false) ...[l10n.leaveUnsent, ?widget.why?.call()],
        ].join(' '),
        style: context.text.subtitle,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(
          l10n.cancel,
          style: TextStyle(color: context.colors.textMuted),
        ),
      ),
      if (_sent case final sent?)
        TextButton(
          key: const Key('leave_unsent'),
          style: TextButton.styleFrom(foregroundColor: context.colors.danger),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(sent ? l10n.continueLabel : l10n.continueAnyway),
        ),
    ],
  );
}

/// Whether this browser goes back to its settings from before sync when
/// [userId] goes.
bool resetsBrowser(WidgetRef ref, String userId) =>
    ref.read(settingsSyncProvider.notifier).browser &&
    syncedSettingsHere(ref.read(prefsProvider), userId).isNotEmpty;
